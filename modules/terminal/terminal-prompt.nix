# The prompt: starship and the bash line editor.
# | Surface | Owns |
# | --- | --- |
# | `.config/starship.toml` | the payload plus `[palettes.workstation]`: the theme pick's roles (a theme consumer), ANSI names with the theme domain off |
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
      ];
      starship =
        palette:
        builtins.readFile ./starship.toml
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
      };
    in
    {
      config = ws.whenOn "terminal" {
        programs.starship.enable = true;

        workstation.theme = ws.whenOn "theme" {
          consumers.starship = {
            file = "starship.toml";
            target = ".config/starship.toml";
            render = t: starship t.palette;
          };
        };
        xdg.configFile."starship.toml" = lib.mkIf (!config.workstation.theme.enable) {
          text = starship ansi;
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
      };
    };
}
