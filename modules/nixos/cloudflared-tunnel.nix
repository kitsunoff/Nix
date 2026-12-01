# Cloudflare tunnel authenticated by a tunnel token (TUNNEL_TOKEN=...).
# A dashboard-managed tunnel gets its routes from Cloudflare; a tunnel created
# with the cloudflared CLI needs its origin set here with `url`.
_: {
  flake.nixosModules.cloudflared-tunnel =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.cloudflaredTunnel;
    in
    {
      options.services.cloudflaredTunnel = {
        enable = lib.mkEnableOption "token-based Cloudflare tunnel";

        environmentFile = lib.mkOption {
          type = lib.types.path;
          description = "File containing TUNNEL_TOKEN=<token>";
        };

        url = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "http://localhost:80";
          description = "Origin for every request of a CLI-created tunnel; null uses dashboard routes";
        };
      };

      config = lib.mkIf cfg.enable {
        systemd.services.cloudflared-tunnel = {
          description = "Cloudflare tunnel";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          serviceConfig = {
            DynamicUser = true;
            EnvironmentFile = cfg.environmentFile;
            ExecStart = lib.escapeShellArgs (
              [
                (lib.getExe pkgs.cloudflared)
                "tunnel"
                "--no-autoupdate"
                "run"
              ]
              ++ lib.optionals (cfg.url != null) [
                "--url"
                cfg.url
              ]
            );
            Restart = "on-failure";
            RestartSec = 10;
          };
        };
      };
    };
}
