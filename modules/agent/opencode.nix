# OpenCode: the nixpkgs package through home-manager's `programs.opencode`,
# the repository skill at `~/.config/opencode/skills/workstation`.
# | `workstation.agent.opencode.expose` | Background server |
# | --- | --- |
# | off | on demand, as OpenCode starts it |
# | on | supervised on 127.0.0.1:49374 (systemd user service, launchd agent), served to the tailnet at `https://<node>.<tailnet>.ts.net/` through the network domain's `serve`; a phone or browser pairs with `opencode pair --url https://<node>.<tailnet>.ts.net` |
# | on, a switch | the running server keeps its sessions (`keep-old`); the next start runs the new package |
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
            # theme `opencode`, the mode following the terminal: the theme
            # domain's dark theme carries its colors
            cli = {
              theme = {
                name = "opencode";
                mode = "system";
              };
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
