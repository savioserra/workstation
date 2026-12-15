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
      version = "1.4.0";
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
