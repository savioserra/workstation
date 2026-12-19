# OpenCode dark: OpenCode's default `opencode` theme in dark mode
# (anomalyco/opencode, packages/tui/src/theme/assets/v2/opencode.json); each role
# names the token it resolves, the hues from the theme's `dark.hue` table.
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
          description = "OpenCode";
          appearance = "dark";
          # the theme defines no terminal palette: the 16 terminal colors stay the terminal's own
          palette = {
            accent = "#7699fe"; # hue.interactive.400 (blue): the selected action, feedback.info
            ok = "#9ee77a"; # text.feedback.success: hue.green.400
            warn = "#f5a742"; # text.feedback.warning
            err = "#ef6c6c"; # text.feedback.error: hue.red.400
            chrome = "#484848"; # border.base
            text = "#ffffff"; # text.base: hue.neutral.100
            shortcut = "#a383e2"; # categorical purple: hue.purple.400
            selected_bg = "#23344b"; # background.action.primary $focused: hue.interactive.600
            selected_fg = "#ffffff"; # text.action.primary $focused: text.base
            inactive = "#808080"; # text.muted: hue.neutral.300
            ramp_start = "#9ee77a"; # feedback.success
            ramp_mid = "#f5a742"; # feedback.warning
            ramp_end = "#ef6c6c"; # feedback.error
            bg = "#080808"; # background.base: hue.neutral.900
            muted = "#808080"; # text.muted: hue.neutral.300
          };
        };
      };
    };
}
