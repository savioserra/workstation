# The database domain: harlequin on the injected starlight themes.
{ wsLib, ... }:
{
  flake.modules.homeManager.database =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
      tokens = ws.themeTokens;
      # the starlight textual themes injected into harlequin's builtin set: both
      # the registration (textual registers every BUILTIN_THEMES entry) and the
      # config validation (VALID_THEMES aliases the same dict) come from here;
      # the palettes evaluate from the theme tokens in nix
      themesPy =
        let
          pyTheme =
            name: p: dark:
            ''"${name}": _StarlightTheme(name="${name}", primary="${p.accent}", secondary="${p.ok}", warning="${p.warn}", error="${p.err}", success="${p.ok}", accent="${p.shortcut}", foreground="${p.text}", background="${p.bg}", surface="${p.bg}", panel="${p.chrome}", dark=${
              if dark then "True" else "False"
            }),'';
        in
        lib.concatStringsSep "\n" [
          "from textual.theme import Theme as _StarlightTheme"
          "BUILTIN_THEMES.update({"
          (pyTheme "starlight-dark" tokens.dark.palette true)
          (pyTheme "starlight-light" tokens.light.palette false)
          "})"
        ];
      harlequinStarlight = pkgs.harlequin.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          cat ${pkgs.writeText "starlight-harlequin-themes.py" themesPy} >> src/harlequin/colors.py
          # the injected starlight pair is ours; the upstream consistency test keeps
          # guarding every theme harlequin ships
          ${pkgs.gnused}/bin/sed -i 's|assert IDE_THEMES == frozenset(VALID_THEMES)|assert IDE_THEMES == frozenset(VALID_THEMES) - {"starlight-dark", "starlight-light"}|' tests/unit_tests/test_hsql.py
        '';
      });
      # the starlight pair rides the theme tokens: without the theme domain
      # harlequin ships its own themes
      harlequinPkg = if tokens == { } then pkgs.harlequin else harlequinStarlight;
    in
    ws.capability [ "database" ] {
      description = "harlequin";
      default = true;
      config = {
        home.packages = [ harlequinPkg ];
        workstation.theme = ws.whenOn "theme" {
          consumers.harlequin = {
            file = "harlequin.toml";
            target = ".config/harlequin/config.toml";
            # harlequin only accepts its builtin textual themes: the appearance maps
            # harlequin only accepts its registered builtin textual themes: the
            # appearance maps onto the injected starlight pair
            render =
              t:
              let
                textual = if t.appearance == "light" then "starlight-light" else "starlight-dark";
              in
              ''
                default_profile = "default"

                [profiles.default]
                theme = "${textual}"
              '';
          };
        };
      };
    };
}
