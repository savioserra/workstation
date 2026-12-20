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
# | `workstation.pubsub.enable` | the legs that carry a runtime: linux; no macOS runtime yet (the bus and its consumers are systemd user units) |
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
      description = "the workstation pubsub bus (linux; no macOS runtime yet)";
      default = pkgs.stdenv.hostPlatform.isLinux;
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
          # the bus and every consumer are systemd user units: a darwin leg
          # carries no runtime to switch on
          assertions = [
            {
              assertion = !pkgs.stdenv.hostPlatform.isDarwin;
              message = "workstation.pubsub: no Darwin runtime yet (the bus and its consumers are systemd user units) — leave it off on macOS";
            }
          ];

          home.packages = [
            pkg.app
          ]
          ++ lib.filter (program: program != null) (
            map (publisher: publisher.program) (lib.attrValues cfg.publishers)
          );
        }

        # the units and the restart read a systemd the assertion above leaves
        # to the linux legs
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
      ];
    };
}
