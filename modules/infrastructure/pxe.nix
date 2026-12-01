# PXE server flake-parts module: exported as flake.flakeModules.pxe and
# used here with no hosts, which gives a discovery-only `nix run .#pxe-server`.
{ inputs, ... }:
let
  inherit (import ../../lib/pxe { inherit (inputs) nixpkgs; }) mkPxeServer;
  flakeModule = import ../../lib/pxe/flake-module.nix { inherit mkPxeServer; };
in
{
  imports = [
    inputs.flake-parts.flakeModules.flakeModules
    flakeModule
  ];

  flake.flakeModules.pxe = flakeModule;

  perSystem =
    { pkgs, ... }:
    {
      checks = import ../../lib/pxe/flake-module-tests.nix {
        inherit pkgs flakeModule;
        inherit (inputs) nixpkgs flake-parts;
      };
    };
}
