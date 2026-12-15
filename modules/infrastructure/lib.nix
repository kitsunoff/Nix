# Reusable library functions exported as flake.lib
{ inputs, ... }:
let
  pxe = import ../../lib/pxe { inherit (inputs) nixpkgs; };
in
{
  flake.lib = {
    inherit (pxe) mkPxeServer;
  };

  perSystem =
    { pkgs, ... }:
    {
      checks = import ../../lib/pxe/tests.nix {
        inherit pkgs;
        inherit (inputs) nixpkgs;
        inherit (pxe) mkPxeServer;
      };
    };
}
