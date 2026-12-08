# Tokyo Night dark: the tokyo-night-tmux night palette (janoamaral/tokyo-night-tmux, src/themes.sh).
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
          description = "Tokyo Night";
          appearance = "dark";
          # the plugin's roles: blue the active border, messages and the session;
          # bblack/bgreen the selection; the 16 terminal colors stay the terminal's own
          palette = {
            accent = "#7aa2f7"; # blue
            ok = "#73daca"; # green
            warn = "#e0af68"; # yellow
            err = "#f7768e"; # red
            chrome = "#414868"; # black
            text = "#a9b1d6"; # foreground
            shortcut = "#bb9af7"; # magenta
            selected_bg = "#2a2f41"; # bblack
            selected_fg = "#41a6b5"; # bgreen
            inactive = "#787c99"; # bwhite: the dimmed foreground of unfocused windows
            ramp_start = "#73daca"; # green
            ramp_mid = "#e0af68"; # yellow
            ramp_end = "#f7768e"; # red
            bg = "#1a1b26"; # background
            muted = "#787c99"; # bwhite
          };
        };
      };
    };
}
