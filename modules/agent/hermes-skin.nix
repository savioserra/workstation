# A hermes skin from the color map tokens: one skin, the pick's file.
# | Surface | Owns |
# | --- | --- |
# | `.hermes/skins/workstation.yaml` | the pick's skin (a theme consumer's target): every color role, `background` = the theme's bg |
# | `display.skin` | `workstation` — the pick's subscriber points it here |
#
# One name, linked into the pick: the gateway's skin watcher repaints every
# live surface when the active skin's file changes, so a pick must move the
# file the active name resolves to — a per-theme name would only move when
# the polarity changed.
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
      launcher = "${config.programs.hermes.package}/hermes-launcher";

      themeReload = pkgs.writeShellApplication {
        name = "workstation-hermes-theme-reload";
        runtimeInputs = [
          pkgs.gnugrep
          pkgs.jq
        ];
        text = ''
          read -r envelope || exit 0
          THEME=$(printf '%s' "$envelope" | jq -r '.data.name // empty')
          [ -n "$THEME" ] || exit 0
          export THEME
          cfg="''${HERMES_HOME:-$HOME/.hermes}/config.yaml"
          if ! grep -qE '^[[:space:]]*skin:[[:space:]]*workstation[[:space:]]*(#.*)?$' "$cfg" 2>/dev/null; then
            ${launcher} config set display.skin workstation </dev/null >/dev/null 2>&1 || true
          fi
        '';
      };

      hermesSkin =
        t:
        let
          p = t.palette;
          colors = {
            background = p.bg;
            banner_title = p.accent;
            banner_accent = p.accent;
            banner_text = p.text;
            banner_dim = p.muted;
            banner_border = p.chrome;
            ui_accent = p.accent;
            ui_tool = p.shortcut;
            ui_label = p.shortcut;
            ui_text = p.text;
            ui_border = p.chrome;
            ui_ok = p.ok;
            ui_warn = p.warn;
            ui_error = p.err;
            prompt = p.text;
            input_rule = p.chrome;
            response_border = p.accent;
            session_label = p.shortcut;
            session_border = p.chrome;
            status_bar_bg = p.bg;
            status_bar_text = p.text;
            status_bar_strong = p.accent;
            status_bar_dim = p.muted;
            status_bar_good = p.ok;
            status_bar_warn = p.warn;
            status_bar_bad = p.err;
            status_bar_critical = p.err;
            completion_menu_bg = p.bg;
            completion_menu_current_bg = p.selected_bg;
            selection_bg = p.selected_bg;
            shell_dollar = p.accent;
            voice_status_bg = p.bg;
          };
        in
        ''
          name: workstation
          description: The workstation ${t.name} theme
          colors:
        ''
        + lib.concatMapStrings (key: "  ${key}: '${colors.${key}}'\n") (lib.attrNames colors);
    in
    {
      config = ws.whenOn "agent" {
        workstation.theme = ws.whenOn "theme" {
          consumers.hermes = {
            file = "hermes-skin.yaml";
            target = ".hermes/skins/workstation.yaml";
            render = hermesSkin;
          };
        };

        # the name is constant: read the config file, never boot the CLI
        # (a launcher start costs seconds on a loaded host, every pick)
        workstation.pubsub = ws.whenOn "theme" (
          ws.whenOn "pubsub" {
            consumers.hermesTheme = {
              events = [ "theme.changed" ];
              kind = "exec";
              command = [ "${themeReload}/bin/workstation-hermes-theme-reload" ];
            };
          }
        );
      };
    };
}
