# CLIProxyAPI - local OpenAI/Claude compatible proxy over CLI subscriptions
# Credentials are created out of band with `cli-proxy-api -claude-login` / `-codex-login`
# and stored in authDir; this module only manages the server config.
{ ... }:
{
  flake.homeModules.cli-proxy-api =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.programs.cliProxyApi;

      configFile = (pkgs.formats.yaml { }).generate "cli-proxy-api-config.yaml" {
        config-version = 8;
        server = {
          inherit (cfg) host port;
        };
        # Empty secret-key disables the management API entirely
        management = {
          secret-key = "";
          # Panel assets would be written next to the config, i.e. into the read-only store
          disable-control-panel = true;
        };
        access.api-keys = cfg.apiKeys;
        oauth = {
          auth-dir = cfg.authDir;
          excluded-models = cfg.excludedModels;
          settings = lib.mapAttrs (
            _channel: models:
            lib.mapAttrsToList (name: length: {
              inherit name;
              max-context-length = length;
            }) models
          ) cfg.contextLengths;
        };
      };

      wrapped = pkgs.symlinkJoin {
        name = "cli-proxy-api-wrapped";
        paths = [ cfg.package ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/cli-proxy-api --add-flags "-config ${configFile}"
        '';
      };

      baseUrl = "http://${if cfg.host == "" then "127.0.0.1" else cfg.host}:${toString cfg.port}";

      # Claude Code routed through the proxy; `claude` itself comes from PATH
      claudeProxy = pkgs.writeShellApplication {
        name = "claude-proxy";
        runtimeInputs = with pkgs; [
          curl
          jq
          fzf
        ];
        text = ''
          base_url="${baseUrl}"
          api_key="${lib.head cfg.apiKeys}"

          model=""
          if [[ $# -gt 0 && "$1" != -* ]]; then
            model="$1"
            shift
          fi

          if [[ -z "$model" ]]; then
            if ! models=$(curl --silent --fail --max-time 5 \
              --header "Authorization: Bearer $api_key" \
              "$base_url/v1/models" | jq --raw-output '.data[].id' | sort); then
              echo "claude-proxy: cli-proxy-api is not reachable at $base_url" >&2
              exit 1
            fi
            if [[ -z "$models" ]]; then
              echo "claude-proxy: proxy returned no models, check credentials in ${cfg.authDir}" >&2
              exit 1
            fi
            model=$(fzf --prompt "model> " --height 40% --reverse <<<"$models")
          fi

          export ANTHROPIC_BASE_URL="$base_url"
          export ANTHROPIC_AUTH_TOKEN="$api_key"
          export ANTHROPIC_MODEL="$model"
          export ANTHROPIC_DEFAULT_OPUS_MODEL="$model"
          export ANTHROPIC_DEFAULT_SONNET_MODEL="$model"
          export ANTHROPIC_DEFAULT_HAIKU_MODEL="$model"

          # Claude Code knows claude-* windows itself; other ids need an explicit size
          declare -A context_lengths=(
          ${lib.concatStringsSep "\n" (
            lib.mapAttrsToList (name: length: "  [${lib.escapeShellArg name}]=${toString length}") (
              lib.foldl' (acc: models: acc // models) { } (lib.attrValues cfg.contextLengths)
            )
          )}
          )
          if [[ "$model" != claude-* && -n "''${context_lengths[$model]:-}" ]]; then
            export CLAUDE_CODE_MAX_CONTEXT_TOKENS="''${context_lengths[$model]}"
          fi

          exec claude "$@"
        '';
      };
    in
    {
      options.programs.cliProxyApi = {
        enable = lib.mkEnableOption "CLIProxyAPI with a generated config";

        package = lib.mkPackageOption pkgs "cli-proxy-api" { };

        host = lib.mkOption {
          type = lib.types.str;
          default = "127.0.0.1";
          description = "Interface to bind to. Empty string binds all interfaces.";
        };

        port = lib.mkOption {
          type = lib.types.port;
          default = 8317;
          description = "Listen port.";
        };

        apiKeys = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ "sk-local-cli-proxy-api" ];
          description = ''
            Client keys accepted by the proxy (not upstream provider keys).
            They end up in the world-readable Nix store, so keep host bound to localhost.
          '';
        };

        authDir = lib.mkOption {
          type = lib.types.str;
          default = "~/.cli-proxy-api";
          description = "Directory with OAuth credential files.";
        };

        excludedModels = lib.mkOption {
          type = lib.types.attrsOf (lib.types.listOf lib.types.str);
          default = { };
          example = {
            codex = [ "gpt-image-*" ];
          };
          description = ''
            Models hidden per OAuth channel (claude, codex, ...).
            Supports prefix*, *suffix and *substring* wildcards; there is no allowlist upstream.
          '';
        };

        contextLengths = lib.mkOption {
          type = lib.types.attrsOf (lib.types.attrsOf lib.types.ints.positive);
          default = { };
          example = {
            codex."gpt-6.1-sol" = 272000;
          };
          description = "Context window advertised per OAuth channel and model.";
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = cfg.apiKeys != [ ];
            message = "programs.cliProxyApi.apiKeys must contain at least one key";
          }
        ];

        home.packages = [
          wrapped
          claudeProxy
        ];
      };
    };
}
