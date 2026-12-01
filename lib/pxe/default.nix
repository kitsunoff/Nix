# PXE boot server with MAC-based automatic NixOS installation.
#
# Known MAC  -> boots a netboot installer that runs the host's disko script,
#               installs its system closure and reboots. After a successful
#               install the server sends that MAC to local disk boot.
# Unknown MAC -> boots a discovery image that reports hardware to the server.
{ nixpkgs }:
let
  inherit (nixpkgs) lib;

  normalizeMac =
    host: mac:
    let
      normalized = lib.toLower (lib.replaceStrings [ "-" ] [ ":" ] mac);
    in
    if builtins.match "([0-9a-f]{2}:){5}[0-9a-f]{2}" normalized != null then
      normalized
    else
      throw "mkPxeServer: host '${host}' has invalid MAC address '${mac}'";

  checkName =
    host:
    lib.throwIf (
      builtins.match "[A-Za-z0-9_-]+" host == null
    ) "mkPxeServer: host name '${host}' may only contain letters, digits, '-' and '_'" host;

  checkTarget =
    host: configuration:
    let
      inherit (configuration.config.system) build;
    in
    if build ? diskoScript && build ? mountScript then
      configuration
    else
      throw ''
        mkPxeServer: host '${host}' configuration has no system.build.diskoScript/mountScript.
        Import disko.nixosModules.disko and define disko.devices in that configuration.'';

  checkUniqueMacs =
    hosts:
    let
      byMac = builtins.groupBy (h: h.mac) (lib.attrValues hosts);
      duplicates = lib.filterAttrs (_: hs: lib.length hs > 1) byMac;
    in
    lib.throwIf (duplicates != { }) "mkPxeServer: duplicate MAC addresses: ${
      lib.concatStringsSep ", " (
        lib.mapAttrsToList (mac: hs: "${mac} (${lib.concatMapStringsSep ", " (h: h.name) hs})") duplicates
      )
    }" hosts;

  netbootFiles = configuration: {
    kernel = "${configuration.config.system.build.kernel}/${configuration.config.system.boot.loader.kernelFile}";
    initrd = "${configuration.config.system.build.netbootRamdisk}/initrd";
    init = "${configuration.config.system.build.toplevel}/init";
  };

  mkPxeServer =
    {
      # Package set of the machine that runs the server (Linux or macOS).
      pkgs,
      name ? "pxe-server",
      # <name> = { mac = "aa:bb:cc:dd:ee:ff"; configuration = <nixosSystem with disko>; }
      hosts ? { },
      # Interface to serve on; null makes --interface mandatory at runtime.
      interface ? null,
      httpPort ? 8080,
      # Seconds before the menu picks its default entry; 0 waits forever.
      menuTimeout ? 30,
      discovery ? { },
    }:
    let
      discoveryCfg = {
        enable = true;
        system = "x86_64-linux";
      }
      // discovery;

      validHosts = checkUniqueMacs (
        lib.mapAttrs (host: cfg: {
          name = checkName host;
          mac = normalizeMac host cfg.mac;
          configuration = checkTarget host cfg.configuration;
        }) hosts
      );
      hostNames = lib.attrNames validHosts;

      installers = lib.mapAttrs (
        host: cfg:
        cfg.configuration.pkgs.nixos {
          imports = [
            (import ./installer.nix {
              name = host;
              target = cfg.configuration;
            })
          ];
        }
      ) validHosts;

      # Boot loaders run on the x86_64 machines, whatever runs the server.
      inherit (import nixpkgs { system = "x86_64-linux"; }) ipxe;

      discoveryImage = (import nixpkgs { inherit (discoveryCfg) system; }).nixos {
        imports = [ ./discovery.nix ];
      };

      kernelArgs = "initrd=initrd loglevel=4 pxe_server=__SERVER__ pxe_port=__PORT__ pxe_mac=\${netX/mac}";

      bootEntry =
        label: dir: configuration:
        let
          files = netbootFiles configuration;
        in
        ''
          :${label}
          kernel http://__SERVER__:__PORT__/${dir}/kernel init=${files.init} ${kernelArgs}
          initrd http://__SERVER__:__PORT__/${dir}/initrd
          boot || goto failed
        '';

      defaultEntry = if discoveryCfg.enable then "discovery" else "exit";

      menu = ''
        #!ipxe

        ${lib.concatMapStrings (
          host: "iseq \${netX/mac} ${validHosts.${host}.mac} && goto install-${host} ||\n"
        ) hostNames}
        :menu
        menu PXE boot: ${name}
        ${lib.optionalString discoveryCfg.enable "item discovery Discover hardware of this machine\n"}item --gap --
        ${
          lib.concatMapStrings (
            host: "item install-${host} Install ${host} (${validHosts.${host}.mac})\n"
          ) hostNames
        }item --gap --
        item exit Boot from local disk
        item shell iPXE shell
        choose --default ${defaultEntry} --timeout ${toString (menuTimeout * 1000)} target && goto ''${target} || goto shell

        ${lib.optionalString discoveryCfg.enable (bootEntry "discovery" "discovery" discoveryImage)}
        ${lib.concatMapStrings (
          host: bootEntry "install-${host}" "install-${host}" installers.${host} + "\n"
        ) hostNames}
        :failed
        echo Boot failed, dropping to menu in 5 seconds...
        sleep 5
        goto menu

        :exit
        exit

        :shell
        shell
      '';

      menuFile = pkgs.writeText "${name}-menu.ipxe" menu;

      assetEntries =
        dir: configuration:
        let
          files = netbootFiles configuration;
        in
        [
          {
            name = "${dir}/kernel";
            path = files.kernel;
          }
          {
            name = "${dir}/initrd";
            path = files.initrd;
          }
        ];

      assets = pkgs.linkFarm "${name}-assets" (
        lib.optionals discoveryCfg.enable (assetEntries "discovery" discoveryImage)
        ++ lib.concatMap (host: assetEntries "install-${host}" installers.${host}) hostNames
      );

      serverIpCommand =
        if pkgs.stdenv.hostPlatform.isDarwin then
          ''/usr/sbin/ipconfig getifaddr "$INTERFACE" || true''
        else
          ''ip -4 -o addr show dev "$INTERFACE" | awk '{print $4}' | cut -d/ -f1 | head -1'';
    in
    (pkgs.writeShellApplication {
      inherit name;
      runtimeInputs =
        with pkgs;
        [
          dnsmasq
          python3
          coreutils
          gawk
        ]
        ++ lib.optional pkgs.stdenv.hostPlatform.isLinux iproute2;
      text = ''
        usage() {
          cat <<'EOF'
        Usage: ${name} [--interface IFACE] [--port PORT] [--state-dir DIR]

        Serves PXE boot (proxy DHCP + TFTP via dnsmasq, HTTP via Python).
        dnsmasq needs root and is started through sudo when not running as root.

          --interface IFACE  network interface facing the machines to boot${
            lib.optionalString (interface != null) " (default: ${interface})"
          }
          --port PORT        HTTP port (default: ${toString httpPort})
          --state-dir DIR    discovery reports and install state
                             (default: ''${XDG_STATE_HOME:-~/.local/state}/pxe-server/${name})
        EOF
        }

        INTERFACE="${lib.optionalString (interface != null) interface}"
        HTTP_PORT="${toString httpPort}"
        STATE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/pxe-server/${name}"

        while [[ $# -gt 0 ]]; do
          case "$1" in
            --interface) INTERFACE="$2"; shift 2 ;;
            --port) HTTP_PORT="$2"; shift 2 ;;
            --state-dir) STATE_DIR="$2"; shift 2 ;;
            --help) usage; exit 0 ;;
            *) echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
          esac
        done

        if [[ -z "$INTERFACE" ]]; then
          echo "ERROR: --interface is required" >&2
          usage >&2
          exit 1
        fi

        SERVER_IP=$(${serverIpCommand})
        if [[ -z "$SERVER_IP" ]]; then
          echo "ERROR: interface $INTERFACE has no IPv4 address" >&2
          exit 1
        fi

        SUDO=""
        if [[ $EUID -ne 0 ]]; then
          SUDO="sudo"
          # Ask for the password now: a prompt from the background dnsmasq
          # below would be lost in the output and dnsmasq would never start.
          echo "dnsmasq needs root for DHCP/TFTP ports."
          sudo --validate
        fi

        mkdir -p "$STATE_DIR"
        # Not $TMPDIR: on macOS its parents are private and dnsmasq reads
        # TFTP files after dropping privileges.
        TFTP_ROOT=$(mktemp -d /tmp/pxe-tftp.XXXXXX)
        HTTP_PID=""
        DNSMASQ_PID=""

        cleanup() {
          trap - EXIT INT TERM
          echo "Stopping PXE server..."
          [[ -n "$HTTP_PID" ]] && kill "$HTTP_PID" 2>/dev/null || true
          [[ -n "$DNSMASQ_PID" ]] && $SUDO kill "$DNSMASQ_PID" 2>/dev/null || true
          rm -rf "$TFTP_ROOT"
        }
        trap cleanup EXIT INT TERM

        # dnsmasq drops privileges before reading TFTP files.
        cp ${ipxe}/undionly.kpxe "$TFTP_ROOT/undionly.kpxe"
        cp ${ipxe}/ipxe.efi "$TFTP_ROOT/ipxe.efi"
        cat > "$TFTP_ROOT/boot.ipxe" <<EOF
        #!ipxe
        isset \''${ip} || dhcp
        chain http://$SERVER_IP:$HTTP_PORT/menu.ipxe?mac=\''${netX/mac}
        EOF
        # Stock iPXE builds fetch autoexec.ipxe before their own DHCP round;
        # serving the same script skips a second proxy DHCP exchange.
        cp "$TFTP_ROOT/boot.ipxe" "$TFTP_ROOT/autoexec.ipxe"
        chmod 755 "$TFTP_ROOT"
        chmod 644 "$TFTP_ROOT"/*

        echo "========================================"
        echo " PXE server: ${name}"
        echo "========================================"
        echo "Interface:  $INTERFACE ($SERVER_IP)"
        echo "HTTP:       http://$SERVER_IP:$HTTP_PORT"
        echo "State:      $STATE_DIR"
        echo "Discovery:  ${if discoveryCfg.enable then "enabled" else "disabled"}"
        echo "Hosts:"
        ${
          if hostNames == [ ] then
            ''echo "  (none)"''
          else
            lib.concatMapStringsSep "\n" (host: ''echo "  ${host}: ${validHosts.${host}.mac}"'') hostNames
        }
        echo

        python3 ${./pxe_server.py} \
          --port "$HTTP_PORT" \
          --assets-dir ${assets} \
          --state-dir "$STATE_DIR" \
          --menu-template ${menuFile} &
        HTTP_PID=$!

        $SUDO ${lib.getExe pkgs.dnsmasq} \
          --no-daemon \
          --port=0 \
          --interface="$INTERFACE" \
          --bind-interfaces \
          --leasefile-ro \
          --dhcp-range="$SERVER_IP,proxy" \
          --dhcp-match=set:ipxe,175 \
          --dhcp-match=set:bios,option:client-arch,0 \
          --dhcp-match=set:efi64,option:client-arch,7 \
          --dhcp-match=set:efi64,option:client-arch,9 \
          --dhcp-boot=tag:ipxe,boot.ipxe \
          --dhcp-boot=tag:!ipxe,tag:bios,undionly.kpxe \
          --dhcp-boot=tag:!ipxe,tag:efi64,ipxe.efi \
          --pxe-service=tag:!ipxe,tag:bios,x86PC,"PXE chainload to iPXE",undionly.kpxe \
          --pxe-service=tag:!ipxe,tag:efi64,x86-64_EFI,"PXE chainload to iPXE",ipxe.efi \
          --enable-tftp \
          --tftp-root="$TFTP_ROOT" \
          --log-dhcp &
        DNSMASQ_PID=$!

        sleep 2
        if ! kill -0 "$HTTP_PID" 2>/dev/null; then
          echo "ERROR: HTTP server exited; is port $HTTP_PORT in use?" >&2
          exit 1
        fi
        if ! $SUDO kill -0 "$DNSMASQ_PID" 2>/dev/null; then
          echo "ERROR: dnsmasq exited, see its output above" >&2
          exit 1
        fi

        echo "PXE server is running. Press Ctrl+C to stop."
        wait -n "$HTTP_PID" "$DNSMASQ_PID"
      '';
    }).overrideAttrs
      (old: {
        passthru = (old.passthru or { }) // {
          inherit
            menu
            assets
            installers
            discoveryImage
            ;
        };
      });
in
{
  inherit mkPxeServer;
}
