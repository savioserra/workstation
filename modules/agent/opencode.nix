# OpenCode: the nixpkgs package through home-manager's `programs.opencode`,
# the authored workstation skill at `~/.config/opencode/skills/workstation`.
{ wsLib, ... }:
{
  flake.modules.homeManager.agent =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
    in
    {
      config = ws.whenOn "agent" {
        programs.opencode = {
          enable = true;
          skills.workstation = ./skills/workstation;
        };
      };
    };
}
