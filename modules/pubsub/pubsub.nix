# The workstation pubsub: one bus process every domain can publish to and
# subscribe from.
# | Surface | Owns |
# | --- | --- |
# | `workstation-pubsub run` | the bus: the publishers' socket, the retained topics, the subscriber fan-out |
# | `workstation-pubsub publish` | one event to the socket, no reply |
# | `workstation-pubsub watch` | attach to a running bus and print every event |
# | `workstation-pubsub exec` / `stream` | a consumer's subscription: one process per event, or one long-lived process |
# | `workstation.pubsub.consumers` | the handlers that subscribe, by name; each is a unit of its own |
# | `workstation.pubsub.publishers` | the domains' publishers, declared with the types they emit |
# | runtime | systemd user units on linux, launchd agents on darwin |
{ wsLib, ... }:
{
  flake.modules.homeManager.pubsub =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
      cfg = config.workstation.pubsub;
      pkg = import ./package.nix { inherit pkgs; };
      isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
      darwinSocket = "${config.xdg.stateHome}/workstation/pubsub.sock";
      darwinState = "${config.xdg.stateHome}/workstation/pubsub";
      darwinLogs = "${config.home.homeDirectory}/Library/Logs";
      darwinEnv = {
        HOME = config.home.homeDirectory;
        XDG_STATE_HOME = config.xdg.stateHome;
      };

      # a consumer is a unit of its own: it attaches to the bus and
      # subscribes, so adding one never restarts the bus
      consumerUnits = lib.mapAttrs' (name: consumer: {
        name = "workstation-pubsub-${name}";
        value = {
          Unit.Description = "the pubsub consumer ${name}";
          Service = {
            ExecStart = lib.concatStringsSep " " (
              [
                "${pkg.app}/bin/workstation-pubsub"
                (if consumer.kind == "stream" then "stream" else "exec")
                "--socket"
                "%t/workstation/pubsub.sock"
                "--events"
                (lib.concatStringsSep "," consumer.events)
                "--"
              ]
              ++ consumer.command
            );
            Restart = "always";
            RestartSec = 1;
          };
          Install.WantedBy = [ "default.target" ];
        };
      }) cfg.consumers;
    in
    ws.capability [ "pubsub" ] {
      description = "the workstation pubsub bus";
      default = true;
      options = {
        program = lib.mkOption {
          type = lib.types.package;
          readOnly = true;
          default = pkg.app;
          defaultText = lib.literalMD "the `workstation-pubsub` program";
          description = "The bus's program (`bin/workstation-pubsub`): publishers call it by store path.";
        };

        consumers = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                events = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  description = "The event types handled: exact types, `prefix.*` wildcards, or `*`.";
                };
                kind = lib.mkOption {
                  type = lib.types.enum [
                    "exec"
                    "stream"
                  ];
                  default = "exec";
                  description = "exec: one process per event, the envelope on stdin; stream: one long-lived process, every matching envelope on stdin, restarted by the bus.";
                };
                command = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  description = "The handler's argv.";
                };
              };
            }
          );
          default = { };
          description = "The handlers that subscribe, by name: each is a unit that attaches to the bus; contributors guard with whenOn \"pubsub\".";
        };

        publishers = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                types = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  description = "The event types this publisher emits.";
                };
                program = lib.mkOption {
                  type = lib.types.nullOr lib.types.package;
                  default = null;
                  description = "The publisher's program; on the user's PATH when set.";
                };
              };
            }
          );
          default = { };
          description = "The bus's publishers by name; the bus itself owns only the socket.";
        };

        socketPath = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          readOnly = true;
          default = if isDarwin then darwinSocket else null;
          defaultText = lib.literalMD "null on linux (the systemd unit's runtime directory), the state home's `workstation/pubsub.sock` on darwin";
          description = "The bus's concrete socket path on legs without a session runtime; null on linux where systemd expands `%t`.";
        };

        historyDays = lib.mkOption {
          type = lib.types.ints.unsigned;
          default = 1;
          description = "The persisted history window in days; older events leave the log. 0 disables it.";
        };

        memoryEvents = lib.mkOption {
          type = lib.types.ints.unsigned;
          default = 512;
          description = "The in-memory history tail; older events leave the ring. 0 disables it.";
        };
      };

      config = lib.mkMerge [
        {
          home.packages = [
            pkg.app
          ]
          ++ lib.filter (program: program != null) (
            map (publisher: publisher.program) (lib.attrValues cfg.publishers)
          );
        }

        # the units and the restart read a systemd: linux legs only
        (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          # the bus holds no user state: a switch restarts it so the running
          # process is the generation's
          workstation.routines.activate.pubsubRestart = ''
            if ${pkgs.systemd}/bin/systemctl --user is-active --quiet workstation-pubsub.service 2>/dev/null; then
              ${pkgs.systemd}/bin/systemctl --user restart workstation-pubsub.service >/dev/null 2>&1 || true
            fi
          '';

          systemd.user.services = consumerUnits // {
            workstation-pubsub = {
              Unit.Description = "the workstation pubsub bus";
              Service = {
                ExecStart = lib.concatStringsSep " " [
                  "${pkg.app}/bin/workstation-pubsub"
                  "run"
                  "--socket"
                  "%t/workstation/pubsub.sock"
                  "--state"
                  "%S/workstation/pubsub"
                  "--history-days"
                  (toString cfg.historyDays)
                  "--memory"
                  (toString cfg.memoryEvents)
                ];
                Restart = "always";
                RestartSec = 1;
              };
              Install.WantedBy = [ "default.target" ];
            };
          };
        })

        # the bus and every consumer are launchd agents on darwin: no session
        # runtime, so they share the state home's socket
        (lib.mkIf isDarwin {
          launchd.agents =
            lib.mapAttrs' (name: consumer: {
              name = "workstation-pubsub-${name}";
              value = {
                enable = true;
                config = {
                  ProgramArguments = [
                    "${pkg.app}/bin/workstation-pubsub"
                    (if consumer.kind == "stream" then "stream" else "exec")
                    "--socket"
                    darwinSocket
                    "--events"
                    (lib.concatStringsSep "," consumer.events)
                    "--"
                  ]
                  ++ consumer.command;
                  EnvironmentVariables = darwinEnv;
                  RunAtLoad = true;
                  KeepAlive = true;
                  ThrottleInterval = 1;
                  StandardOutPath = "${darwinLogs}/workstation-pubsub-${name}.log";
                  StandardErrorPath = "${darwinLogs}/workstation-pubsub-${name}.log";
                };
              };
            }) cfg.consumers
            // {
              workstation-pubsub = {
                enable = true;
                config = {
                  ProgramArguments = [
                    "${pkg.app}/bin/workstation-pubsub"
                    "run"
                    "--socket"
                    darwinSocket
                    "--state"
                    darwinState
                    "--history-days"
                    (toString cfg.historyDays)
                    "--memory"
                    (toString cfg.memoryEvents)
                  ];
                  EnvironmentVariables = darwinEnv;
                  RunAtLoad = true;
                  KeepAlive = true;
                  ThrottleInterval = 1;
                  StandardOutPath = "${darwinLogs}/workstation-pubsub.log";
                  StandardErrorPath = "${darwinLogs}/workstation-pubsub.log";
                };
              };
            };
        })
      ];
    };
}
