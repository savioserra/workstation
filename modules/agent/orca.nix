# Orca: the IDE for parallel agents, the member `agent/orca` (off by default;
# init and setup ask it). Every host runs the same three pieces.
# | Piece | linux | darwin |
# | --- | --- | --- |
# | the app | the release `.deb`: its ELF files linked against nixpkgs, Chromium's setuid helper dropped; the desktop entry | the release zip's signed `Orca.app` at `~/Applications/Orca.app` |
# | the CLI | `orca`, `orca-ide` | `orca` |
# | the server | `orca-server`: a systemd user service | `orca-server`: a launchd agent |
# | Server | |
# | --- | --- |
# | runtime | the app's own (`ORCA_SERVE_RUNTIME=electron`): opening the app opens a window of the served process |
# | address | the tailnet IPv4 on 6768, bound and advertised, read at each start |
# | pairing | `workstation join`: every two reachable hosts, both ways |
# | display (linux) | a graphical session's start and stop restart the server onto it; Xvfb without one |
# | sandbox (linux) | Chromium's user-namespace sandbox; off for root and under an AppArmor user-namespace restriction |
# | updates | read-only store copies: a version moves with a repo commit |
# | data | `~/.config/orca` (linux), `~/Library/Application Support/orca` (darwin), left in place when Orca leaves |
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
      isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
      system = pkgs.stdenv.hostPlatform.system;
      version = "1.4.314";
      port = 6768;
      release = "https://github.com/stablyai/orca/releases/download/v${version}";
      systemctl = "${pkgs.systemd}/bin/systemctl";
      unsupported = throw "workstation.agent.orca: no Orca release for ${system}";

      debs = {
        x86_64-linux = {
          arch = "amd64";
          hash = "sha256-bA5Bzg2h32RLNv4YqpQs/sLdSlLZTRg0sgyTQA9UDzI=";
        };
        aarch64-linux = {
          arch = "arm64";
          hash = "sha256-9nyxKz9vUTiDer9QNxqjHaSFlIEknlfsDv6ov//YXZI=";
        };
      };
      zips = {
        aarch64-darwin = {
          file = "Orca-${version}-arm64-mac.zip";
          hash = "sha256-zHt3OmaSK3jmKs9J5NQaijfQUuTZ2t6quRNv2248OBM=";
        };
        x86_64-darwin = {
          file = "Orca-${version}-mac.zip";
          hash = "sha256-cQcoxtNquZwYZ+r3GfEFlfzNc7YNxTaSYANTTAIiy8g=";
        };
      };

      linuxApp =
        let
          deb = debs.${system} or unsupported;
        in
        pkgs.stdenv.mkDerivation {
          pname = "orca-app";
          inherit version;
          src = pkgs.fetchurl {
            url = "${release}/orca-ide_${version}_${deb.arch}.deb";
            inherit (deb) hash;
          };
          nativeBuildInputs = [
            pkgs.autoPatchelfHook
            pkgs.dpkg
          ];
          buildInputs = with pkgs; [
            alsa-lib
            at-spi2-atk
            at-spi2-core
            cairo
            cups
            dbus
            expat
            glib
            gtk3
            libdrm
            libgbm
            libnotify
            libsecret
            libuuid
            libx11
            libxcb
            libxcomposite
            libxdamage
            libxext
            libxfixes
            libxkbcommon
            libxrandr
            libxscrnsaver
            libxshmfence
            libxtst
            nspr
            nss
            pango
            stdenv.cc.cc.lib
            systemd
            vulkan-loader
          ];
          runtimeDependencies = with pkgs; [
            libGL
            libnotify
            libsecret
            (lib.getLib systemd)
            vulkan-loader
            wayland
          ];
          # the server template keeps the release's bytes: orcad checks them
          # before it stages a server on another host
          dontAutoPatchelf = true;
          autoPatchelfIgnoreMissingDeps = [
            "libc.musl-x86_64.so.1"
            "libc.musl-aarch64.so.1"
          ];
          unpackPhase = "dpkg-deb -x $src .";
          installPhase = ''
            runHook preInstall
            mkdir -p $out/bin $out/share
            cp -a opt $out/
            cp -a usr/share/applications usr/share/icons $out/share/
            rm $out/opt/Orca/chrome-sandbox
            ln -s ../opt/Orca/resources/bin/orca-ide $out/bin/orca-ide
            ln -s ../opt/Orca/resources/bin/orca-ide $out/bin/orca
            cat > $out/bin/orca-desktop <<EOF
            #!${pkgs.runtimeShell}
            # the namespace sandbox, or none where root or AppArmor forbids it
            if [ "\$(id -u)" = 0 ] || [ "\$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" = 1 ]; then
              exec $out/opt/Orca/orca-ide --no-sandbox "\$@"
            fi
            exec $out/opt/Orca/orca-ide "\$@"
            EOF
            chmod +x $out/bin/orca-desktop
            substituteInPlace $out/share/applications/orca-ide.desktop \
              --replace-fail /opt/Orca/orca-ide $out/bin/orca-desktop
            runHook postInstall
          '';
          postFixup = ''
            a=$out/opt/Orca
            autoPatchelf -- $a/orca-ide $a/chrome_crashpad_handler $a/*.so* \
              $a/resources/bin $a/resources/node_modules $a/resources/agent-browser-linux-* \
              $a/resources/app.asar.unpacked
          '';
        };

      darwinApp =
        let
          zip = zips.${system} or unsupported;
        in
        pkgs.stdenvNoCC.mkDerivation {
          pname = "orca-app";
          inherit version;
          src = pkgs.fetchurl {
            url = "${release}/${zip.file}";
            inherit (zip) hash;
          };
          nativeBuildInputs = [ pkgs.unzip ];
          dontUnpack = true;
          # the signed bundle as released
          dontFixup = true;
          installPhase = ''
            runHook preInstall
            unzip -q $src
            mkdir -p $out/Applications $out/bin
            cp -a Orca.app $out/Applications
            ln -s $out/Applications/Orca.app/Contents/Resources/bin/orca $out/bin/orca
            runHook postInstall
          '';
        };

      app = if isDarwin then darwinApp else linuxApp;
      cli = if isDarwin then "${app}/bin/orca" else "${app}/bin/orca-ide";

      server = ws.script {
        name = "orca-server";
        file = ./files/orca-server.sh;
        prelude = ''
          cli=${cli}
          port=${toString port}
          tailscale=${pkgs.tailscale}/bin/tailscale
          xvfb=${lib.optionalString (!isDarwin) "${pkgs.xvfb}/bin"}
        '';
      };
      # a login shell: agents and terminals the server starts get the operator's PATH
      serverArgs = [
        "${pkgs.bashInteractive}/bin/bash"
        "-lc"
        "exec ${server}/bin/orca-server"
      ];

      cliLinks = ws.script {
        name = "workstation-orca-cli-links";
        inputs = [ pkgs.coreutils ];
        file = ./files/orca-cli-links.sh;
      };
    in
    ws.capability [ "agent" "orca" ] {
      description = "Orca: the app, its CLI and its server on the tailnet";
      config = lib.mkMerge [
        (ws.requireOn "network" "workstation.agent.orca: the server listens on the tailnet — workstation add network")

        {
          workstation.routines.teardown.orcaCliLinks = {
            owner = "agent/orca";
            body = ''
              ${cliLinks}/bin/workstation-orca-cli-links
            '';
          };
        }

        (lib.mkIf (!isDarwin) {
          home.packages = [ app ];
          systemd.user.services.orca-server = {
            Unit = {
              Description = "Orca server";
              StartLimitIntervalSec = 0;
            };
            Service = {
              ExecStart = lib.escapeShellArgs serverArgs;
              Restart = "always";
              RestartSec = 10;
            };
            Install.WantedBy = [ "default.target" ];
          };
          # the server on the display a graphical session brings, off it when the session ends
          systemd.user.services.orca-server-display = {
            Unit = {
              Description = "Orca server onto the graphical session";
              PartOf = [ "graphical-session.target" ];
              After = [ "graphical-session.target" ];
            };
            Service = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${systemctl} --user try-restart orca-server.service";
              ExecStop = "${systemctl} --user try-restart orca-server.service";
            };
            Install.WantedBy = [ "graphical-session.target" ];
          };
          home.activation.orcaServer = lib.hm.dag.entryAfter [ "reloadSystemd" ] ''
            if ${systemctl} --user show-environment >/dev/null 2>&1 &&
              ! ${systemctl} --user is-active --quiet orca-server.service; then
              run ${systemctl} --user start orca-server.service ||
                echo "workstation: orca server failed to start — journalctl --user -u orca-server"
            fi
          '';
        })

        (lib.mkIf isDarwin {
          home.packages = [
            (pkgs.runCommand "orca-cli" { } ''
              mkdir -p $out/bin
              ln -s ${cli} $out/bin/orca
            '')
          ];
          home.file."Applications/Orca.app".source = "${app}/Applications/Orca.app";
          launchd.agents.orca-server = {
            enable = true;
            config = {
              ProgramArguments = serverArgs;
              RunAtLoad = true;
              KeepAlive = true;
              ThrottleInterval = 10;
              StandardOutPath = "${config.home.homeDirectory}/Library/Logs/orca-server.log";
              StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/orca-server.log";
            };
          };
          home.activation.orcaServer = lib.hm.dag.entryAfter [ "setupLaunchAgents" ] ''
            run /bin/launchctl kickstart "gui/$(id -u)/org.nix-community.home.orca-server" >/dev/null 2>&1 || true
          '';
        })
      ];
    };
}
