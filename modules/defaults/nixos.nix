# Personal defaults for NixOS hosts
{ lib, ... }:
{
  flake.nixosModules.nixos-defaults = {
    services.openssh = {
      enable = lib.mkDefault true;
      settings = {
        PasswordAuthentication = lib.mkDefault false;
        KbdInteractiveAuthentication = lib.mkDefault false;
        PermitRootLogin = lib.mkDefault "prohibit-password";
      };
    };

    security.sudo.wheelNeedsPassword = lib.mkDefault false;

    nix.settings = {
      experimental-features = lib.mkDefault [
        "nix-command"
        "flakes"
      ];
      trusted-users = lib.mkDefault [
        "root"
        "@wheel"
      ];
    };

    time.timeZone = lib.mkDefault "Europe/Moscow";
  };
}
