# Checks for the PXE flake-parts module: evaluates small flakes that import it.
{
  pkgs,
  nixpkgs,
  flake-parts,
  flakeModule,
}:
let
  inherit (pkgs) lib;
  inherit (pkgs.stdenv.hostPlatform) system;

  target = nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      {
        boot.loader.grub.enable = false;
        fileSystems."/".device = "/dev/sda1";
        system.stateVersion = "25.11";
      }
      (
        { pkgs, ... }:
        {
          system.build.diskoScript = pkgs.writeShellScript "disko" "true";
          system.build.mountScript = pkgs.writeShellScript "mount" "true";
        }
      )
    ];
  };

  mkTestFlake =
    pxe:
    flake-parts.lib.mkFlake
      {
        inputs = {
          inherit nixpkgs;
          self = {
            outPath = ./.;
            inputs = { };
          };
        };
      }
      {
        systems = [ system ];
        imports = [ flakeModule ];
        perSystem._module.args.pkgs = pkgs;
        inherit pxe;
      };

  withHost = mkTestFlake {
    interface = "eth1";
    hosts.node1 = {
      mac = "AA-BB-CC-DD-EE-FF";
      configuration = target;
    };
  };

  renamed = mkTestFlake { name = "lab-pxe"; };

  badMac = mkTestFlake {
    hosts.node1 = {
      mac = "nope";
      configuration = target;
    };
  };

  fails = expr: !(builtins.tryEval (builtins.deepSeq expr expr)).success;

  failures = lib.runTests {
    testPackage = {
      expr = withHost.packages.${system}.pxe-server.passthru.installers ? node1;
      expected = true;
    };
    testApp = {
      expr = lib.hasSuffix "/bin/pxe-server" withHost.apps.${system}.pxe-server.program;
      expected = true;
    };
    testMacNormalized = {
      expr = lib.hasInfix "aa:bb:cc:dd:ee:ff" withHost.packages.${system}.pxe-server.passthru.menu;
      expected = true;
    };
    testCustomName = {
      expr = renamed.apps.${system} ? lab-pxe;
      expected = true;
    };
    testBadMacRejected = {
      expr = fails badMac.packages.${system}.pxe-server.passthru.menu;
      expected = true;
    };
  };
in
{
  pxe-flake-module =
    if failures == [ ] then
      pkgs.runCommand "pxe-flake-module-tests" { } "touch $out"
    else
      throw "pxe-flake-module tests failed:\n${lib.generators.toPretty { } failures}";
}
