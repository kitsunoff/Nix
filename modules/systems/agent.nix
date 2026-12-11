# Agent - GMKtec M5 PLUS (Ryzen 7 5825U, 32 GB, 1 TB NVMe)
# DeepSeek Harness behind nginx basic auth, published through a Cloudflare
# tunnel at dsh.parasha.cloud; Claude Code and Codex for interactive use.
# Installed over PXE: nix run .#pxe-server -- --interface <iface>
# The PXE installer puts agent-bootstrap on the disk (hardware, disk,
# network, SSH); the full system is then built on the host itself:
#   nixos-rebuild switch --flake .#agent \
#     --target-host root@192.168.2.10 --build-host root@192.168.2.10
{ config, ... }:
let
  domain = "dsh.parasha.cloud";
  address = "192.168.2.10";

  user = "kitsunoff";
  sshKeys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDP+5J89h0Ehwd1DMw6q9hTf0tfJAgtjBDbDkLDeTSgDtNul/6owCajbnaZ4J9YOXtGalwRndL8yz05DFhj5vZL/bJvbF7/hbydJFJA6hhXmKTKlVJbJGIz4j1Az2h50ddqORCaoBFdlu5hffwfgiFscSK4ueZxHQmQdkB7DzPTmb/oTwfH2vx03Jvpz1v73RGMf3/jMpgxGrEmL6Mcr+TPd//M4jDEUqHfXbNOS5I+WYihCcsUGECDcH10gwPcBvFEzMoMGBA7nndwCbYJwCWDl08pNjIOSV4DfpYNtlQzlI9YBHmlwjarO1HOuaX+brIC19EkosZW0IO3KROAgzhV1SopOWNkZim6LhhC9RLBU99rX7fCS3sYkNskRspz+jguKsasnffHIFh9hU938SyM0s5ciLoH5sM6O4E9JmleJMYEREDDQ8To6NijE3AK7WTpL3lCUuXBe3JrnO/rUk7JhKILZ8DVyNuYMiFZweyGzC5d/m9iNV36+aKOAJPku0M= kitsunoff@MacBook-Pro-Maxim.local"
  ];

  base = [
    # Hardware
    (
      { modulesPath, ... }:
      {
        imports = [ "${modulesPath}/installer/scan/not-detected.nix" ];
        boot = {
          initrd.availableKernelModules = [
            "nvme"
            "xhci_pci"
            "ahci"
            "usbhid"
            "usb_storage"
            "sd_mod"
          ];
          kernelModules = [ "kvm-amd" ];
          loader = {
            systemd-boot.enable = true;
            efi.canTouchEfiVariables = true;
          };
        };
        hardware = {
          cpu.amd.updateMicrocode = true;
          enableRedistributableFirmware = true;
        };
      }
    )

    # Disk: 1G ESP + btrfs subvolumes with a swapfile
    {
      disko.devices.disk.main = {
        type = "disk";
        device = "/dev/nvme0n1";
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            root = {
              size = "100%";
              content = {
                type = "btrfs";
                extraArgs = [ "-f" ];
                subvolumes =
                  let
                    mountOptions = [
                      "compress=zstd"
                      "noatime"
                    ];
                  in
                  {
                    "@root" = {
                      mountpoint = "/";
                      inherit mountOptions;
                    };
                    "@nix" = {
                      mountpoint = "/nix";
                      inherit mountOptions;
                    };
                    "@home" = {
                      mountpoint = "/home";
                      inherit mountOptions;
                    };
                    "@var" = {
                      mountpoint = "/var";
                      inherit mountOptions;
                    };
                    "@swap" = {
                      mountpoint = "/.swapvol";
                      swap.swapfile.size = "16G";
                    };
                  };
              };
            };
          };
        };
      };
    }

    # Network: static address on the port the router is plugged into
    {
      networking = {
        useDHCP = false;
        interfaces.enp2s0.ipv4.addresses = [
          {
            inherit address;
            prefixLength = 24;
          }
        ];
        defaultGateway = "192.168.2.1";
        nameservers = [
          "192.168.2.1"
          "1.1.1.1"
        ];
        firewall.allowedTCPPorts = [
          22
          80
        ];
      };
    }

    { system.stateVersion = "26.05"; }
  ];

  services = [
    # Secrets: encrypted for the admin key and this host's SSH host key
    (
      { config, ... }:
      {
        sops = {
          defaultSopsFile = ../../secrets/agent.yaml;
          age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
          secrets = {
            deepseek-api-key = { };
            cloudflared-token = { };
            nginx-basic-auth.owner = config.services.nginx.user;
          };
          templates = {
            "deepseek-harness.env".content = ''
              DEEPSEEK_API_KEY=${config.sops.placeholder.deepseek-api-key}
            '';
            "cloudflared.env".content = ''
              TUNNEL_TOKEN=${config.sops.placeholder.cloudflared-token}
            '';
          };
        };
      }
    )

    # Services
    (
      { config, pkgs, ... }:
      {
        services.deepseekHarness = {
          enable = true;
          publicUrl = "https://${domain}/";
          trustedHosts = [
            domain
            address
          ];
          environmentFile = config.sops.templates."deepseek-harness.env".path;
          nginx = {
            enable = true;
            serverName = domain;
            basicAuthFile = config.sops.secrets.nginx-basic-auth.path;
          };
        };

        # The agent may run sudo; dsh is reachable from the internet behind
        # basic auth and its own token, so this is root for whoever passes them
        users.users.${config.services.deepseekHarness.user}.extraGroups = [ "wheel" ];
        # Without a password: the service has no TTY to type one into
        security.sudo.extraRules = [
          {
            users = [ config.services.deepseekHarness.user ];
            commands = [
              {
                command = "ALL";
                options = [ "NOPASSWD" ];
              }
            ];
          }
        ];

        services.cloudflaredTunnel = {
          enable = true;
          environmentFile = config.sops.templates."cloudflared.env".path;
          # Tunnel created with `cloudflared tunnel create agent`
          url = "http://localhost:80";
        };

        environment.systemPackages = with pkgs; [
          claude-code
          codex
          gh
          pnpm
          git
          tmux
          htop
          jq
        ];

      }
    )

    # Headless game and Wine testing from the harness: Proton, steam-run,
    # gamescope. Rendering uses /dev/dri/renderD128 (world rw), so the
    # agent user needs no video group.
    (
      { config, lib, ... }:
      {
        hardware.graphics = {
          enable = true;
          # 32-bit OpenGL for Counter-Strike Nexon and 32-bit Wine prefixes
          enable32Bit = true;
        };

        # Brings steam-run with the full FHS environment; unfree is allowed
        # globally in auto-import.nix
        programs.steam.enable = true;
        programs.gamescope.enable = true;
        # Plain Linux binaries (GE-Proton, umu) outside the FHS environment
        programs.nix-ld.enable = true;

        # `nix` for the harness, after the module's PATH entries
        systemd.services.deepseek-harness.path = lib.mkAfter [ config.nix.package ];
      }
    )
  ];
in
{
  flake.nixosHosts = {
    agent = {
      inherit user sshKeys;
      extraModules = base ++ services;
    };

    # Minimal system installed over PXE
    agent-bootstrap = {
      hostname = "agent";
      inherit user sshKeys;
      extraModules = base;
    };
  };

  pxe.hosts.agent = {
    mac = "84:47:09:47:a7:a5";
    configuration = config.flake.nixosConfigurations.agent-bootstrap;
  };
}
