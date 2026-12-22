# The prompt: starship and the bash line editor.
# | Surface | Owns |
# | --- | --- |
# | `.config/starship.toml` | the payload plus `[palettes.workstation]`: the theme pick's roles (a theme consumer), ANSI names with the theme domain off |
# | `.config/starship-tmux.toml` | with the tmux member: the same render minus the `tmux` profile's segments, the prompt of every tmux pane (`TMUX_PANE`); the pane border carries them |
# | ble.sh | bash's line editor, loaded before the starship init (starship hooks it natively); a past prompt trims to its λ line while the directory stays the same; exit marks from the prompt's status segment |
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
      roles = [
        "accent"
        "ok"
        "warn"
        "err"
        "shortcut"
        "muted"
        "text"
      ];
      payload = lib.replaceStrings [ "@host@" ] [ hostLabel ] (builtins.readFile ./starship.toml);
      # user@host's host: the machine's canonical name; uname's short name
      # on a machine without one
      hostLabel =
        let
          host = config.workstation.machine.host;
        in
        if host != null && builtins.match "[A-Za-z0-9._-]+" host != null then
          host
        else
          "$(uname -n | cut -d. -f1)";
      # the `tmux` profile's modules: `$name` and `${custom.name}` tokens
      border = map builtins.head (
        builtins.filter builtins.isList (
          builtins.split "([$][{][^}]*[}]|[$][a-z_]+)" (builtins.fromTOML payload).profiles.tmux
        )
      );
      formatLine = m: m + "\\\n";
      missing = builtins.filter (m: !lib.hasInfix (formatLine m) payload) border;
      # the prompt inside a tmux pane: the format without the border's modules
      inTmux =
        assert lib.assertMsg (
          missing == [ ]
        ) "starship.toml: the tmux profile names ${toString missing}, absent from the format";
        lib.replaceStrings (map formatLine border) (map (_: "") border) payload;
      starship =
        body: palette:
        body
        + ''

          [palettes.workstation]
        ''
        + lib.concatMapStrings (role: "${role} = \"${palette.${role}}\"\n") roles;
      ansi = {
        accent = "cyan";
        ok = "green";
        warn = "yellow";
        err = "red";
        shortcut = "purple";
        muted = "bright-black";
        text = "white";
      };
      tmuxOn = config.workstation.terminal.tmux.enable;
      themeOff = ws.themeTokens == { };
      # a tmux pane's shell renders the in-tmux prompt; any other shell the full one
      configSwitch = ''
        if [ -n "''${TMUX_PANE-}" ]; then
          export STARSHIP_CONFIG="$HOME/.config/starship-tmux.toml"
        elif [ "''${STARSHIP_CONFIG-}" = "$HOME/.config/starship-tmux.toml" ]; then
          unset STARSHIP_CONFIG
        fi
      '';
    in
    {
      config = ws.whenOn "terminal" (
        lib.mkMerge [
          {
            programs.starship.enable = true;

            workstation.theme = ws.whenOn "theme" {
              consumers.starship = {
                file = "starship.toml";
                target = ".config/starship.toml";
                render = t: starship payload t.palette;
              };
              consumers.starshipTmux = ws.whenOn [ "terminal" "tmux" ] {
                file = "starship-tmux.toml";
                target = ".config/starship-tmux.toml";
                render = t: starship inTmux t.palette;
              };
            };
            xdg.configFile."starship.toml" = lib.mkIf themeOff {
              text = starship payload ansi;
            };
            xdg.configFile."starship-tmux.toml" = lib.mkIf (themeOff && tmuxOn) {
              text = starship inTmux ansi;
            };

            # ble.sh runs hooks as `LINENO=… BASH_COMMAND=… eval`: both exported to
            # children; the first PRECMD hook un-exports them for direnv's env diff
            programs.bash.initExtra = lib.mkOrder 100 ''
              if [[ $- == *i* && -t 0 && -t 1 && ''${TERM:-dumb} != dumb && -z ''${BLE_VERSION-} ]]; then
                source ${pkgs.blesh}/share/blesh/ble.sh --attach=prompt
                if [[ ''${BLE_VERSION-} ]]; then
                  bleopt prompt_ps1_transient=trim:same-dir exec_errexit_mark=
                  blehook PRECMD+-='builtin export -n LINENO BASH_COMMAND'
                fi
              fi
            '';
          }
          (ws.whenOn [ "terminal" "tmux" ] {
            programs.bash.initExtra = lib.mkOrder 150 configSwitch;
            programs.zsh.initContent = lib.mkOrder 150 configSwitch;
          })
        ]
      );
    };
}
