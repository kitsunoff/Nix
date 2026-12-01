# Cloudflare tunnel authenticated by a tunnel token.
# Public hostnames and their origins are configured in the Cloudflare
# dashboard; the host only needs the token (TUNNEL_TOKEN=...).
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
            ExecStart = "${lib.getExe pkgs.cloudflared} tunnel --no-autoupdate run";
            Restart = "on-failure";
            RestartSec = 10;
          };
        };
      };
    };
}
