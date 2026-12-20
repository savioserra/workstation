# The terminal's own colors: the workstation theme's background and
# foreground, as the OSC sequences every terminal understands.
# | Surface | Owns |
# | --- | --- |
# | `.config/workstation/terminal-colors` | the pick's sequences (a theme consumer) |
# | the shell init | the sequences at every local shell's start |
# | the pick's subscriber | the sequences right after a pick |
{ wsLib, ... }:
{
  flake.modules.homeManager.terminal =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
      program = ws.script {
        name = "workstation-terminal-colors";
        inputs = [
          pkgs.coreutils
          pkgs.gnused
          pkgs.tmux
        ];
        file = ./files/workstation-terminal-colors.sh;
      };
      # OSC 11 (the background), OSC 10 (the foreground), OSC 4 (the palette).
      # Nix strings do not carry escape bytes: the JSON parser does.
      esc = builtins.fromJSON "\"\\u001b\"";
      bel = builtins.fromJSON "\"\\u0007\"";
      # a pick repaints the terminal at once
      themeReload = pkgs.writeShellApplication {
        name = "workstation-terminal-colors-theme";
        runtimeInputs = [ pkgs.jq ];
        text = ''
          read -r envelope || exit 0
          THEME=$(printf '%s' "$envelope" | jq -r '.data.name // empty')
          [ -n "$THEME" ] || exit 0
          export THEME
          ${program}/bin/workstation-terminal-colors || true
        '';
      };
      osc =
        t:
        lib.concatStrings [
          "${esc}]11;${t.palette.bg}${bel}"
          "${esc}]10;${t.palette.text}${bel}"
          (
            if t.ansi != null then
              "${esc}]4;${lib.concatStringsSep ";" (lib.imap0 (i: c: "${toString i};${c}") t.ansi)}${bel}"
            else
              ""
          )
        ];
    in
    {
      config = ws.whenOn "terminal" {
        workstation.theme = ws.whenOn "theme" {
          consumers.terminalColors = {
            file = "terminal-colors";
            target = ".config/workstation/terminal-colors";
            render = osc;
          };
        };

        workstation.pubsub = ws.whenOn "theme" (
          ws.whenOn "pubsub" {
            consumers.terminalColorsTheme = {
              events = [ "theme.changed" ];
              kind = "exec";
              command = [ "${themeReload}/bin/workstation-terminal-colors-theme" ];
            };
          }
        );

        # every local shell paints the terminal with the pick
        programs.bash.initExtra = lib.mkOrder 155 ''
          ${program}/bin/workstation-terminal-colors || true
        '';
        programs.zsh.initContent = lib.mkOrder 155 ''
          ${program}/bin/workstation-terminal-colors || true
        '';
      };
    };
}
