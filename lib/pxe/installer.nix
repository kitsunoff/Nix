# Netboot auto-installer image for one host.
# Boots into RAM, partitions the disk with the target's disko script,
# installs the target system closure (baked into the image), reports
# completion to the PXE server and reboots.
{ name, target }:
{
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  inherit (target.config.system) build;
  inherit (build) toplevel;

  reportInstalled = pkgs.writeShellScript "pxe-report-installed" ''
    server=$(grep -oP 'pxe_server=\K\S+' /proc/cmdline || true)
    port=$(grep -oP 'pxe_port=\K\S+' /proc/cmdline || echo 8080)
    mac=$(grep -oP 'pxe_mac=\K\S+' /proc/cmdline || true)
    if [[ -z "$server" || -z "$mac" ]]; then
      echo "No pxe_server/pxe_mac on kernel command line, not reporting."
      exit 0
    fi
    for _ in $(seq 1 10); do
      if curl --silent --fail --max-time 5 --request POST \
          --header "Content-Type: application/json" \
          --data "{\"mac\": \"$mac\", \"host\": \"${name}\"}" \
          "http://$server:$port/api/installed"; then
        echo
        echo "Reported install completion to $server:$port"
        exit 0
      fi
      sleep 3
    done
    echo "WARNING: could not report to the PXE server."
    echo "If network boot is first in the boot order, this machine will reinstall."
  '';
in
{
  imports = [ "${modulesPath}/installer/netboot/netboot-minimal.nix" ];

  networking.hostName = "${name}-installer";

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = lib.mkForce "yes";
      PermitEmptyPasswords = lib.mkForce "yes";
    };
  };
  users.users.root.initialHashedPassword = lib.mkForce "";

  systemd.services.pxe-installer = {
    description = "PXE auto-installer for ${name}";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = with pkgs; [
      nixos-install-tools
      nix
      util-linux
      coreutils
      gnugrep
      curl
    ];
    serviceConfig = {
      Type = "oneshot";
      StandardOutput = "journal+console";
      StandardError = "journal+console";
    };
    script = ''
      set -euo pipefail

      echo "=========================================="
      echo " PXE auto-installer: ${name}"
      echo " System: ${toplevel}"
      echo "=========================================="

      echo "Partitioning and formatting disks (disko)..."
      ${build.diskoScript}

      echo "Mounting filesystems..."
      ${build.mountScript}

      echo "Installing NixOS..."
      nixos-install --no-root-passwd --no-channel-copy --system ${toplevel}

      ${reportInstalled}

      echo "Installation complete, rebooting in 5 seconds..."
      sleep 5
      systemctl reboot
    '';
  };

  boot.kernelParams = [
    "console=tty0"
    "console=ttyS0,115200"
  ];
  documentation.enable = false;
  system.stateVersion = lib.trivial.release;
}
