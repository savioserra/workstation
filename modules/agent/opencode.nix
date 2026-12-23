# OpenCode: the nixpkgs package through home-manager's `programs.opencode`,
# the repository skill at `~/.config/opencode/skills/workstation`.
# | `workstation.agent.opencode.expose` | Background server |
# | --- | --- |
# | off | on demand, as OpenCode starts it |
# | on | supervised on 127.0.0.1:49374 (systemd user service, launchd agent), served to the tailnet at `https://<node>.<tailnet>.ts.net/` through the network domain's `serve`; a phone or browser pairs with `opencode pair --url https://<node>.<tailnet>.ts.net` |
# | on, a switch | the unit is kept (`keep-old`); the restart below decides |
# | any, a switch | a running server whose package, `~/.config/opencode` files or memory config moved restarts after a yes on the terminal; without one, or inside it, `workstation-opencode-restart` later |
# | Theme | Source |
# | --- | --- |
# | the theme domain on | `workstation`: `themes/workstation.json` links the pick's render (classic's document on the pick's appearance, its UI tokens from the theme roles); a pick sends the TUIs SIGUSR2, which re-reads it |
# | the theme domain off | `opencode-classic` |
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
      cfg = config.workstation.agent.opencode;
      isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
      port = 49374;
      # a login shell: the server's tools run with the operator's PATH
      serverArgs = [
        "${pkgs.bashInteractive}/bin/bash"
        "-lc"
        "exec ${config.programs.opencode.package}/bin/opencode serve --service --hostname 127.0.0.1 --port ${toString port}"
      ];
      systemctl = "${pkgs.systemd}/bin/systemctl";

      classic = lib.importJSON ../theme/files/opencode-classic.json;
      # one workstation theme as an OpenCode theme document: both modes on the
      # pick's hue table, the UI tokens from the roles, syntax and diffs classic's
      openCodeTheme =
        t:
        let
          p = t.palette;
          hues.hue = classic.${t.appearance}.hue;
        in
        builtins.toJSON (
          classic
          // {
            dark = hues;
            light = hues;
            base = lib.recursiveUpdate classic.base {
              background = {
                base = p.bg;
                action.primary."$focused" = p.selected_bg;
              };
              border.base = p.chrome;
              text = {
                base = p.text;
                muted = p.muted;
                action.primary = {
                  "$focused" = p.selected_fg;
                  "$selected" = p.accent;
                };
                formfield = lib.genAttrs [
                  "$hovered"
                  "$focused"
                  "$pressed"
                  "$selected"
                ] (_: p.accent);
                feedback = {
                  error.base = p.err;
                  warning.base = p.warn;
                  success.base = p.ok;
                };
              };
            };
          }
        );
      # what a running server loaded: the package, the files under
      # ~/.config/opencode (themes reload on their own, SIGUSR2) and the
      # memory client's config the hindsight plugin reads
      restartInputs = lib.concatStringsSep " " (
        [ "${configuredPackage}" ]
        ++ lib.mapAttrsToList (_: f: "${f.source}") (
          lib.filterAttrs (
            n: f: f.enable && lib.hasPrefix "opencode/" n && !lib.hasPrefix "opencode/themes/" n
          ) config.xdg.configFile
        )
        ++ lib.optional (
          config.home.file ? ".hindsight/coding-agent.json"
        ) "${config.home.file.".hindsight/coding-agent.json".source}"
      );
      serverRestart = ws.script {
        name = "workstation-opencode-restart";
        inputs = [
          pkgs.coreutils
          pkgs.gawk
        ]
        ++ lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.procps;
        file = ./files/opencode-server-restart.sh;
        prelude = ''
          want=${lib.escapeShellArg restartInputs}
          unit=${
            if !cfg.expose then
              "none"
            else if isDarwin then
              "launchd"
            else
              "systemd"
          }
          systemctl=${if isDarwin then "systemctl" else systemctl}
        '';
      };

      themeReload = ws.script {
        name = "workstation-opencode-theme-reload";
        file = ./files/opencode-theme-reload.sh;
      };

      # a tmux server's environment predates a new session file: carry the
      # declared layers in the launcher so no OpenCode launch depends on it
      cliConfig = builtins.toJSON (
        { "$schema" = "https://opencode.ai/v2/cli.json"; } // config.programs.opencode.cli
      );
      configuredPackage = pkgs.symlinkJoin {
        name = "opencode-configured-${pkgs.opencode.version}";
        paths = [ pkgs.opencode ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        inherit (pkgs.opencode) passthru meta;
        postBuild = ''
          wrapProgram $out/bin/opencode \
            --set OPENCODE_CONFIG ${lib.escapeShellArg "${config.xdg.configHome}/opencode/home-manager.json"} \
            --set OPENCODE_CLI_CONFIG_CONTENT ${lib.escapeShellArg cliConfig}
        '';
      };
    in
    ws.capability [ "agent" "opencode" ] {
      description = "the OpenCode runtime and its background server";
      default = true;
      options = {
        expose = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Keep OpenCode's background server up and serve it to the tailnet at `https://<node>.<tailnet>.ts.net/`, through the network domain.";
        };
        model = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "provider/model";
          description = "The model in OpenCode's declared settings; null follows OpenCode's own selection. Set per machine in hosts/local/machine.json.";
        };
      };

      config = lib.mkMerge [
        {
          programs.opencode = {
            enable = true;
            package = configuredPackage;
            skills.workstation = ./opencode-skills/workstation;
            # the declared layers (home-manager.json, OPENCODE_CLI_CONFIG_CONTENT)
            # sit over OpenCode's own files, which stay writable by its TUI
            mutableSettings = true;
            validateFiles = {
              config = true;
              cli = true;
            };
            settings = lib.mkMerge [
              { update = "disable"; }
              (lib.mkIf (cfg.model != null) { model = cfg.model; })
            ];
            # the mode follows the terminal; the name: the theme section below
            cli = {
              theme.mode = "system";
              animations = true;
              session = {
                sidebar = "hide";
                thinking = "show";
                verbosity = "low";
                grouping = "auto";
                image_preview = true;
                new_location = "launch";
              };
              tabs = {
                mode = "off";
                layout = "vertical";
                indicators = "status";
              };
              diffs.view = "auto";
              attention.notifications = true;
            };
          };
        }

        {
          home.packages = [ serverRestart ];
          workstation.routines.activate.opencodeServerRestart = "${serverRestart}/bin/workstation-opencode-restart --switch";
        }

        { programs.opencode.cli.theme.name = lib.mkDefault "opencode-classic"; }

        (ws.whenOn "theme" {
          programs.opencode.cli.theme.name = "workstation";
          workstation.theme.consumers.opencode = {
            file = "opencode.json";
            target = ".config/opencode/themes/workstation.json";
            render = openCodeTheme;
          };
        })

        (ws.whenOn "theme" (
          ws.whenOn "pubsub" {
            workstation.pubsub.consumers.opencodeTheme = {
              events = [ "theme.changed" ];
              command = [ "${themeReload}/bin/workstation-opencode-theme-reload" ];
            };
          }
        ))

        (lib.mkIf cfg.expose (
          ws.requireOn "network" "workstation.agent.opencode.expose: served through the network domain — workstation add network"
        ))

        (lib.mkIf cfg.expose (
          ws.whenOn "network" {
            workstation.network.serve.opencode = {
              path = "/";
              target = "http://127.0.0.1:${toString port}";
            };
          }
        ))

        (lib.mkIf (cfg.expose && !isDarwin) {
          systemd.user.services.opencode-server = {
            Unit = {
              Description = "OpenCode background server";
              X-SwitchMethod = "keep-old";
            };
            Service = {
              ExecStart = lib.escapeShellArgs serverArgs;
              Restart = "on-failure";
              RestartSec = 10;
            };
            Install.WantedBy = [ "default.target" ];
          };
          # a server OpenCode already started answers the port: the unit's start exits 0
          home.activation.opencodeServer = lib.hm.dag.entryAfter [ "reloadSystemd" ] ''
            if ${systemctl} --user show-environment >/dev/null 2>&1 &&
              ! ${systemctl} --user is-active --quiet opencode-server.service; then
              run ${systemctl} --user start opencode-server.service ||
                echo "workstation: opencode server failed to start — journalctl --user -u opencode-server"
            fi
          '';
        })

        (lib.mkIf (cfg.expose && isDarwin) {
          launchd.agents.opencode-server = {
            enable = true;
            config = {
              ProgramArguments = serverArgs;
              RunAtLoad = true;
              KeepAlive.SuccessfulExit = false;
              ThrottleInterval = 10;
              StandardOutPath = "${config.home.homeDirectory}/Library/Logs/opencode-server.log";
              StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/opencode-server.log";
            };
          };
        })
      ];
    };
}
