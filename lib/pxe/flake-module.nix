# flake-parts module: declare PXE hosts once, get `nix run .#<name>`.
#
#   imports = [ inputs.my-nixos.flakeModules.pxe ];
#   pxe = {
#     interface = "en7";
#     hosts.node1 = {
#       mac = "aa:bb:cc:dd:ee:ff";
#       configuration = self.nixosConfigurations.node1;  # must import disko
#     };
#   };
{ mkPxeServer }:
{ lib, config, ... }:
let
  cfg = config.pxe;

  hostType = lib.types.submodule {
    options = {
      mac = lib.mkOption {
        type = lib.types.strMatching "([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}";
        example = "aa:bb:cc:dd:ee:ff";
        description = "MAC address that boots this host's installer.";
      };
      configuration = lib.mkOption {
        type = lib.types.raw;
        description = "nixosSystem to install; must provide disko's system.build.diskoScript.";
      };
    };
  };
in
{
  options.pxe = {
    name = lib.mkOption {
      type = lib.types.strMatching "[A-Za-z0-9_-]+";
      default = "pxe-server";
      description = "Name of the generated package and app.";
    };
    hosts = lib.mkOption {
      type = lib.types.attrsOf hostType;
      default = { };
      description = "Hosts installed automatically when they boot from the network.";
    };
    interface = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Default network interface; null makes --interface mandatory.";
    };
    httpPort = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "HTTP port for boot files and the API.";
    };
    menuTimeout = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 30;
      description = "Seconds before the boot menu picks its default entry; 0 waits forever.";
    };
    discovery = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Offer the hardware discovery image to machines with unknown MACs.";
      };
      system = lib.mkOption {
        type = lib.types.str;
        default = "x86_64-linux";
        description = "Architecture of the discovery image.";
      };
    };
  };

  config.perSystem =
    { pkgs, ... }:
    let
      server = mkPxeServer {
        inherit pkgs;
        inherit (cfg)
          name
          interface
          httpPort
          menuTimeout
          discovery
          ;
        hosts = lib.mapAttrs (_: host: { inherit (host) mac configuration; }) cfg.hosts;
      };
    in
    {
      packages.${cfg.name} = server;
      apps.${cfg.name} = {
        type = "app";
        program = lib.getExe server;
        meta.description = "PXE boot server with automatic NixOS installation";
      };
    };
}
