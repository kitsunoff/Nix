# Checks for the PXE library: Python server unit tests and
# evaluation-time assertions on mkPxeServer output.
{
  pkgs,
  nixpkgs,
  mkPxeServer,
}:
let
  inherit (pkgs) lib;

  # Minimal target that satisfies the disko contract without depending on disko.
  mkTarget =
    extra:
    nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        {
          boot.loader.grub.enable = false;
          fileSystems."/".device = "/dev/sda1";
          system.stateVersion = "25.11";
        }
        ({ pkgs, ... }: extra pkgs)
      ];
    };

  diskoTarget = mkTarget (pkgs: {
    system.build.diskoScript = pkgs.writeShellScript "disko" "true";
    system.build.mountScript = pkgs.writeShellScript "mount" "true";
  });

  plainTarget = mkTarget (_: { });

  server = mkPxeServer {
    inherit pkgs;
    hosts.node1 = {
      mac = "AA:BB:CC:DD:EE:FF";
      configuration = diskoTarget;
    };
  };

  noDiscovery = mkPxeServer {
    inherit pkgs;
    discovery.enable = false;
    hosts.node1 = {
      mac = "aa:bb:cc:dd:ee:ff";
      configuration = diskoTarget;
    };
  };

  fails = expr: !(builtins.tryEval (builtins.deepSeq expr expr)).success;

  inherit (server.passthru) menu;

  failures = lib.runTests {
    testMacRouting = {
      expr = lib.hasInfix "iseq \${netX/mac} aa:bb:cc:dd:ee:ff && goto install-node1 ||" menu;
      expected = true;
    };
    testInstallerReportsBack = {
      expr = lib.hasInfix "pxe_mac=\${netX/mac}" menu;
      expected = true;
    };
    testDiscoveryEntry = {
      expr = lib.hasInfix ":discovery" menu;
      expected = true;
    };
    testDiscoveryDisabled = {
      expr = lib.hasInfix ":discovery" noDiscovery.passthru.menu;
      expected = false;
    };
    testDefaultIsLocalBootWithoutDiscovery = {
      expr = lib.hasInfix "--default exit" noDiscovery.passthru.menu;
      expected = true;
    };
    testHostsExposed = {
      expr = lib.attrNames server.passthru.installers;
      expected = [ "node1" ];
    };
    testRequiresDisko = {
      expr =
        fails
          (mkPxeServer {
            inherit pkgs;
            hosts.node1 = {
              mac = "aa:bb:cc:dd:ee:ff";
              configuration = plainTarget;
            };
          }).passthru.menu;
      expected = true;
    };
    testRejectsBadMac = {
      expr =
        fails
          (mkPxeServer {
            inherit pkgs;
            hosts.node1 = {
              mac = "not-a-mac";
              configuration = diskoTarget;
            };
          }).passthru.menu;
      expected = true;
    };
    testRejectsBadHostName = {
      expr =
        fails
          (mkPxeServer {
            inherit pkgs;
            hosts."node 1" = {
              mac = "aa:bb:cc:dd:ee:ff";
              configuration = diskoTarget;
            };
          }).passthru.menu;
      expected = true;
    };
    testRejectsDuplicateMac = {
      expr =
        fails
          (mkPxeServer {
            inherit pkgs;
            hosts = {
              a = {
                mac = "aa:bb:cc:dd:ee:ff";
                configuration = diskoTarget;
              };
              b = {
                mac = "AA:BB:CC:DD:EE:FF";
                configuration = diskoTarget;
              };
            };
          }).passthru.menu;
      expected = true;
    };
  };
in
{
  pxe-lib =
    if failures == [ ] then
      pkgs.runCommand "pxe-lib-tests" { } "touch $out"
    else
      throw "pxe-lib tests failed:\n${lib.generators.toPretty { } failures}";

  pxe-server-py =
    pkgs.runCommand "pxe-server-py-tests"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        cp ${./pxe_server.py} pxe_server.py
        cp ${./test_pxe_server.py} test_pxe_server.py
        python3 -m unittest -v test_pxe_server 2>&1
        touch $out
      '';
}
