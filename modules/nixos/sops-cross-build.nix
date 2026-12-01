# Build sops-install-secrets with Go cross-compilation from another system.
# The Go toolchain corrupts its own memory when x86_64-linux is emulated by
# Rosetta on the Colima builder, and sops-nix has no binary cache, so x86_64
# hosts built from the Mac compile it natively on aarch64-linux instead.
_: {
  flake.nixosModules.sops-cross-build =
    {
      config,
      lib,
      pkgs,
      inputs,
      ...
    }:
    let
      cfg = config.sops.crossBuildFrom;
      goArch = {
        x86_64-linux = "amd64";
        aarch64-linux = "arm64";
      };
      targetSystem = pkgs.stdenv.hostPlatform.system;

      crossBuilt =
        let
          buildPkgs = import inputs.nixpkgs { system = cfg; };
          native = (import inputs.sops-nix.outPath { pkgs = buildPkgs; }).sops-install-secrets;
          binDir = "linux_${goArch.${targetSystem}}";
        in
        native.overrideAttrs (old: {
          env = (old.env or { }) // {
            GOARCH = goArch.${targetSystem};
            CGO_ENABLED = "0";
          };
          # go install puts cross-compiled binaries into bin/<os>_<arch>
          postInstall = (old.postInstall or "") + ''
            mv $out/bin/${binDir}/* $out/bin/
            rmdir $out/bin/${binDir}
          '';
        });
    in
    {
      options.sops.crossBuildFrom = lib.mkOption {
        type = lib.types.nullOr (lib.types.enum (lib.attrNames goArch));
        default = null;
        example = "aarch64-linux";
        description = "Build sops-install-secrets on this system with Go cross-compilation";
      };

      config = lib.mkIf (cfg != null && cfg != targetSystem) {
        sops.package = crossBuilt;
      };
    };
}
