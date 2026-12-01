# Netboot discovery image for machines with an unknown MAC.
# Collects a hardware report and posts it to the PXE server.
{
  lib,
  pkgs,
  modulesPath,
  ...
}:
{
  imports = [ "${modulesPath}/installer/netboot/netboot-minimal.nix" ];

  networking.hostName = lib.mkForce "discovery";

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = lib.mkForce "yes";
      PermitEmptyPasswords = lib.mkForce "yes";
    };
  };
  users.users.root.initialHashedPassword = lib.mkForce "";

  systemd.services.pxe-discovery = {
    description = "PXE hardware discovery";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = with pkgs; [
      iproute2
      gnugrep
      coreutils
      gawk
      util-linux
      jq
      curl
      hostname
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StandardOutput = "journal+console";
      StandardError = "journal+console";
    };
    script = ''
      set -euo pipefail

      cmdline_arg() { grep -oP "$1=\K\S+" /proc/cmdline || true; }

      # The MAC iPXE booted from; fall back to the first non-loopback link.
      MAC=$(cmdline_arg pxe_mac)
      if [[ -n "$MAC" ]]; then
        IFACE=$(ip -o link | grep -i "$MAC" | awk -F': ' '{print $2}' | head -1)
      else
        IFACE=$(ip -o link show | grep -v ' lo:' | head -1 | awk -F': ' '{print $2}')
        MAC=$(cat "/sys/class/net/$IFACE/address")
      fi
      hostname "discovery-$(echo "$MAC" | tr -d ':')"

      for _ in $(seq 1 30); do
        ip route | grep -q default && break
        sleep 1
      done
      IP_ADDR=$(ip -4 -o addr show "$IFACE" | awk '{print $4}' | cut -d/ -f1 | head -1)

      PAYLOAD=$(jq --null-input \
        --arg mac "$MAC" \
        --arg ip "$IP_ADDR" \
        --argjson interfaces "$(ip -j link show | jq --compact-output '[.[] | select(.ifname != "lo") | {name: .ifname, mac: .address}]')" \
        --argjson disks "$(lsblk -J -o NAME,SIZE,TYPE,MODEL,SERIAL | jq --compact-output '[.blockdevices[] | select(.type == "disk")]')" \
        --argjson memory_kb "$(awk '/MemTotal/ {print $2}' /proc/meminfo)" \
        --arg cpu_model "$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2 | xargs || true)" \
        --argjson cpu_cores "$(nproc)" \
        --arg vendor "$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo unknown)" \
        --arg product "$(cat /sys/class/dmi/id/product_name 2>/dev/null || echo unknown)" \
        --arg serial "$(cat /sys/class/dmi/id/product_serial 2>/dev/null || echo unknown)" \
        --arg discovered_at "$(date -Iseconds)" \
        '{
          mac: $mac,
          ip: $ip,
          interfaces: $interfaces,
          disks: $disks,
          memory_gb: ($memory_kb / 1024 / 1024 | floor),
          cpu: { model: $cpu_model, cores: $cpu_cores },
          system: { vendor: $vendor, product: $product, serial: $serial },
          discovered_at: $discovered_at
        }')

      echo "$PAYLOAD" | jq .

      SERVER=$(cmdline_arg pxe_server)
      PORT=$(cmdline_arg pxe_port)
      if [[ -n "$SERVER" ]] && curl --silent --fail --max-time 10 --request POST \
          --header "Content-Type: application/json" --data "$PAYLOAD" \
          "http://$SERVER:''${PORT:-8080}/api/discover"; then
        echo
        echo "Reported to $SERVER"
      else
        echo "Could not report to the PXE server; report saved to /tmp/discovery.json"
        echo "$PAYLOAD" > /tmp/discovery.json
      fi

      echo "MAC: $MAC  IP: $IP_ADDR  (ssh root@$IP_ADDR, empty password)"
    '';
  };

  environment.systemPackages = with pkgs; [
    jq
    pciutils
    usbutils
    dmidecode
    lshw
  ];

  boot.kernelParams = [
    "console=tty0"
    "console=ttyS0,115200"
  ];
  documentation.enable = false;
  system.stateVersion = lib.trivial.release;
}
