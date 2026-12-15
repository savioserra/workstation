# The workstation pubsub: one bus process every domain can publish to and
# subscribe from.
# | Surface | Owns |
# | --- | --- |
# | `workstation-pubsub run` | the bus: the publishers' socket, the retained topics, the consumers |
# | `workstation-pubsub publish` | one event to the socket, no reply |
# | `workstation.pubsub.consumers` | the handlers the bus dispatches to, by name |
# | `workstation.pubsub.publishers` | the domains' publishers, declared with the types they emit |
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

      # the handlers the bus reads at start
      manifest = pkgs.writeText "workstation-pubsub-consumers.json" (
        builtins.toJSON (
          lib.mapAttrsToList (name: consumer: {
            inherit name;
            inherit (consumer) events kind command;
          }) cfg.consumers
        )
      );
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
          description = "The bus's consumers by name; contributors guard with whenOn \"pubsub\".";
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
          type = lib.types.int;
          default = 1;
          description = "The persisted history window; older events leave the log.";
        };

        memoryEvents = lib.mkOption {
          type = lib.types.int;
          default = 512;
          description = "The in-memory history tail; older events leave the ring.";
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

        # the bus runs as a systemd user service: linux legs only
        (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          # the bus holds no user state: a switch restarts it so the running
          # process is the generation's
          workstation.routines.activate.pubsubRestart = ''
            if ${pkgs.systemd}/bin/systemctl --user is-active --quiet workstation-pubsub.service 2>/dev/null; then
              ${pkgs.systemd}/bin/systemctl --user restart workstation-pubsub.service >/dev/null 2>&1 || true
            fi
          '';

          systemd.user.services.workstation-pubsub = {
            Unit.Description = "the workstation pubsub bus";
            Service = {
              ExecStart = lib.concatStringsSep " " [
                "${pkg.app}/bin/workstation-pubsub"
                "run"
                "--manifest"
                manifest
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
        })
      ];
    };
}
