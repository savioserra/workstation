# The Ghostty member: the terminal app on both legs — nixpkgs' build on
# linux, an inline pin of the official signed bundle on macOS (nixpkgs carries
# no darwin build): the release files' universal zip,
# release.files.ghostty.org/<version>/ghostty-macos-universal.zip.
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
      isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
      version = "1.4.0";
      themeReload = pkgs.writeShellApplication {
        name = "workstation-ghostty-theme-reload";
        runtimeInputs = lib.optionals pkgs.stdenv.hostPlatform.isLinux [ pkgs.procps ];
        text = ''
          read -r _envelope || exit 0
          # Ghostty reloads its config on SIGUSR2; no match is no running app.
          ${
            if isDarwin then "/usr/bin/pkill" else "pkill"
          } -USR2 -f '(^|/)(ghostty|\.ghostty-wrapped)( |$)' 2>/dev/null || true
        '';
      };
      macApp = pkgs.stdenvNoCC.mkDerivation {
        pname = "ghostty";
        inherit version;
        # the dmg is APFS, which undmg cannot read: the zip beside it
        src = pkgs.fetchurl {
          url = "https://release.files.ghostty.org/${version}/ghostty-macos-universal.zip";
          hash = "sha256-7Mno3t6oixmqG+Ib5M9X3WDRd5q1OC1eYHC9atfQtUA=";
        };
        nativeBuildInputs = [ pkgs.unzip ];
        dontUnpack = true;
        installPhase = ''
          runHook preInstall
          unzip -q $src
          mkdir -p $out/Applications
          cp -a Ghostty.app $out/Applications
          runHook postInstall
        '';
      };
    in
    ws.capability [ "terminal" "ghostty" ] {
      description = "the Ghostty terminal app";
      default = true;
      config = lib.mkMerge [
        {
          # the pick owns only the colors; Ghostty's config stays user-owned
          workstation.theme = ws.whenOn "theme" {
            consumers.ghostty = {
              file = "ghostty.conf";
              target = ".config/ghostty/workstation-theme.conf";
              activate = ''
                mkdir -p ${lib.escapeShellArg "${config.xdg.configHome}/ghostty"}
                ghostty_config=${lib.escapeShellArg "${config.xdg.configHome}/ghostty/config"}
                if [ ! -f "$ghostty_config" ] || ! ${pkgs.gnugrep}/bin/grep -qxF 'config-file = workstation-theme.conf' "$ghostty_config"; then
                  printf '%s\n' 'config-file = workstation-theme.conf' >>"$ghostty_config"
                fi
              '';
              render =
                t:
                let
                  p = t.palette;
                in
                ''
                  background = ${p.bg}
                  foreground = ${p.text}
                '';
            };
          };

          workstation.pubsub = ws.whenOn "theme" (
            ws.whenOn "pubsub" {
              consumers.ghosttyTheme = {
                events = [ "theme.changed" ];
                kind = "exec";
                command = [ "${themeReload}/bin/workstation-ghostty-theme-reload" ];
              };
            }
          );
        }
        (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
          home.file."Applications/Ghostty.app".source = "${macApp}/Applications/Ghostty.app";
        })
        (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          home.packages = [ pkgs.ghostty ];
          # the XDG default terminal: the desktop entry launchers read for
          # x-scheme-handler/terminal
          xdg.mimeApps = {
            enable = true;
            defaultApplications."x-scheme-handler/terminal" = [ "com.mitchellh.ghostty.desktop" ];
          };
        })
      ];
    };
}
