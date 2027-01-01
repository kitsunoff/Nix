# DeepSeek Harness web UI as a system service, with an optional nginx proxy.
# dsh listens on loopback only; nginx keeps the browser-facing Host header,
# which dsh must trust via trustedHosts.
_: {
  flake.nixosModules.deepseek-harness =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.deepseekHarness;
    in
    {
      options.services.deepseekHarness = {
        enable = lib.mkEnableOption "DeepSeek Harness web UI";

        package = lib.mkOption {
          type = lib.types.package;
          default = pkgs.deepseek-harness;
          description = "DeepSeek Harness package";
        };

        user = lib.mkOption {
          type = lib.types.str;
          default = "agent";
          description = "Unprivileged user the agent runs as; it executes commands in its workspace";
        };

        port = lib.mkOption {
          type = lib.types.port;
          default = 3080;
          description = "Loopback port of the web UI";
        };

        publicUrl = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "https://dsh.example.com/";
          description = "Browser-facing URL advertised by dsh";
        };

        trustedHosts = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Browser-facing authorities dsh accepts (host or host:port)";
        };

        environmentFile = lib.mkOption {
          type = lib.types.nullOr lib.types.path;
          default = null;
          description = "File with DEEPSEEK_API_KEY and other provider credentials";
        };

        extraPackages = lib.mkOption {
          type = lib.types.listOf lib.types.package;
          default = with pkgs; [
            bash
            coreutils
            findutils
            gnugrep
            gnused
            git
            ripgrep
            curl
            pnpm
          ];
          description = "Tools available to the agent";
        };

        nginx = {
          enable = lib.mkEnableOption "nginx reverse proxy in front of dsh";

          serverName = lib.mkOption {
            type = lib.types.str;
            description = "Public host name served by nginx";
          };

          basicAuthFile = lib.mkOption {
            type = lib.types.nullOr lib.types.path;
            default = null;
            description = "Optional htpasswd file readable by nginx. When unset, dsh handles authentication itself.";
          };
        };
      };

      config = lib.mkIf cfg.enable {
        users.users.${cfg.user} = {
          isNormalUser = true;
          description = "DeepSeek Harness agent";
        };

        systemd.tmpfiles.rules = [ "d /home/${cfg.user}/workspace 0750 ${cfg.user} users -" ];

        systemd.services.deepseek-harness = {
          description = "DeepSeek Harness web UI";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          # systemd does not load the NixOS login shell's PATH. Keep wrappers
          # first, while preserving explicitly provisioned agent tools.
          path = [ "/run/wrappers" ] ++ cfg.extraPackages ++ [ "/run/current-system/sw" ];
          environment = {
            HOME = "/home/${cfg.user}";
            DSH_HOME = "/home/${cfg.user}/.dsh";
            # DSH's workspace-write sandbox already permits /tmp, not ~/.cache.
            XDG_CACHE_HOME = "/tmp/deepseek-harness-cache";
            npm_config_update_notifier = "false";
          };
          serviceConfig = {
            User = cfg.user;
            # Keep the temporary cache private to this service and remove it
            # when the unit stops. The per-command DSH sandbox is unchanged.
            PrivateTmp = true;
            WorkingDirectory = "/home/${cfg.user}/workspace";
            # Optional so the service still starts before secrets are deployed
            EnvironmentFile = lib.mkIf (cfg.environmentFile != null) "-${cfg.environmentFile}";
            ExecStart = lib.escapeShellArgs (
              [
                (lib.getExe cfg.package)
                "--profile"
                "web"
                "--no-open"
                "--port"
                (toString cfg.port)
              ]
              ++ lib.optionals (cfg.publicUrl != null) [
                "--public-url"
                cfg.publicUrl
              ]
              ++ lib.optionals (cfg.trustedHosts != [ ]) ([ "--trusted-host" ] ++ cfg.trustedHosts)
            );
            Restart = "on-failure";
            RestartSec = 10;
          };
        };

        services.nginx = lib.mkIf cfg.nginx.enable {
          enable = true;
          recommendedProxySettings = true;
          virtualHosts.${cfg.nginx.serverName} = {
            default = true;
            inherit (cfg.nginx) basicAuthFile;
            locations."/" = {
              proxyPass = "http://127.0.0.1:${toString cfg.port}";
              proxyWebsockets = true;
              extraConfig = ''
                proxy_buffering off;
                proxy_read_timeout 1h;
                proxy_send_timeout 1h;
                client_max_body_size 100m;
              '';
            };
          };
        };
      };
    };
}
