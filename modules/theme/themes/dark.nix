# OpenCode Classic dark: OpenCode's `opencode-classic` theme in dark mode
# (anomalyco/opencode v2.4.1, packages/tui/src/theme/assets/v2/opencode-classic.json,
# vendored as modules/theme/files/opencode-classic.json); the roles derive from
# that document through ../classic.nix, over the theme's `dark.hue` table.
{ wsLib, ... }:
{
  flake.modules.homeManager.theme =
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
      config = ws.whenOn "theme" {
        workstation.theme.themes.dark = lib.mapAttrsRecursive (_: lib.mkDefault) {
          description = "OpenCode Classic";
          appearance = "dark";
          # the theme defines no terminal palette: the 16 terminal colors stay the terminal's own
          palette = import ../classic.nix (lib.importJSON ../files/opencode-classic.json) {
            mode = "dark";
          };
        };
      };
    };
}
