# Custom packages overlay
{ pkgs }:

let
  ccusage = pkgs.callPackage ./ccusage.nix { };
  nodejs-official = pkgs.callPackage ./nodejs-official.nix { };
in
{
  inherit ccusage nodejs-official;
  vibe-kanban = pkgs.callPackage ./vibe-kanban.nix { };
  lazybeads = pkgs.callPackage ./lazybeads.nix { };
  cli-proxy-api = pkgs.callPackage ./cli-proxy-api.nix { };
  claude-statusline = pkgs.callPackage ./claude-statusline.nix { inherit ccusage; };
  openspec = pkgs.callPackage ./openspec.nix { };
  teamclaude = pkgs.callPackage ./teamclaude.nix { };
  deepseek-harness = pkgs.callPackage ./deepseek-harness.nix { nodejs = nodejs-official; };
}
