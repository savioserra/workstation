# OpenCode Classic dark: OpenCode's `opencode-classic` theme in dark mode
# (anomalyco/opencode v2.4.1, packages/tui/src/theme/assets/v2/opencode-classic.json,
# vendored as modules/agent/files/opencode-classic.json); each role names the token
# it resolves, the hues from the theme's `dark.hue` table.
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
          palette = {
            accent = "#fab283"; # hue.interactive.200 (orange): the selected action, formfields
            ok = "#7fd88f"; # text.feedback.success: hue.green.200
            warn = "#f5a742"; # text.feedback.warning
            err = "#e06c75"; # text.feedback.error: hue.red.200
            chrome = "#484848"; # border.base
            text = "#eeeeee"; # text.base: hue.neutral.200
            shortcut = "#9d7cd8"; # hue.accent.200 (purple)
            selected_bg = "#fab283"; # background.action.primary $focused: hue.interactive.200
            selected_fg = "#0a0a0a"; # text.action.primary $focused: hue.neutral.800
            inactive = "#808080"; # text.muted: hue.neutral.400
            ramp_start = "#7fd88f"; # feedback.success
            ramp_mid = "#f5a742"; # feedback.warning
            ramp_end = "#e06c75"; # feedback.error
            bg = "#0a0a0a"; # background.base: hue.neutral.800
            muted = "#808080"; # text.muted: hue.neutral.400
          };
        };
      };
    };
}
