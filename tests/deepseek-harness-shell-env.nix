# nix eval --impure --json "path:$PWD#nixosConfigurations.agent.config.systemd.services.deepseek-harness" \
#   --apply "import $PWD/tests/deepseek-harness-shell-env.nix"
service:
let
  path = builtins.filter builtins.isString (builtins.split ":" service.environment.PATH);
in
assert path != [ ] && builtins.elem "/run/wrappers/bin" path;
assert builtins.elem "/run/current-system/sw/bin" path;
assert service.environment.XDG_CACHE_HOME == "/tmp/deepseek-harness-cache";
assert service.serviceConfig.PrivateTmp;
true
