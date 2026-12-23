# Agent memory: Hindsight, the member `agent/memory` (off by default; init and
# setup ask it).
# | Mode | Server | Client |
# | --- | --- | --- |
# | local | `hindsight-server` on 127.0.0.1: a systemd user service (linux), a launchd agent (darwin) | the coding-agents plugin in OpenCode, `~/.hindsight/coding-agent.json` |
# | local, `expose` | the same, served to the tailnet at `https://<node>.<tailnet>.ts.net/hindsight` (the network domain's `serve`) | the same |
# | remote | the server at `url` | the same |
# | Local server | Source |
# | --- | --- |
# | the server | `hindsight-api-slim` from `hindsight/uv.lock`, through `uv run --frozen` on the Python and uv of `hindsight/mise.lock` |
# | the LLM | the operator's `~/.config/hindsight/llm.env`; absent, the server stays down |
# | the data | `~/.pg0/instances/hindsight-workstation`, left in place when the server leaves |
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
      cfg = config.workstation.agent.memory;
      local = cfg.mode == "local";
      isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
      port = 9077;
      apiUrl = if local then "http://127.0.0.1:${toString port}" else cfg.url;

      pluginSource = pkgs.fetchzip {
        url = "https://registry.npmjs.org/@vectorize-io/hindsight-coding-agents/-/hindsight-coding-agents-0.9.1.tgz";
        hash = "sha256-jW5XsWAiIcUckEw0PVrs1ESEDOENQjjLCklM9L5PyRE=";
      };
      # the plugin source with the fallback-bank patch: adds the fallbackBankId
      # config key and routes sessions outside a Git repository to that bank
      plugin =
        pkgs.runCommand "hindsight-coding-agents-0.9.1"
          {
            nativeBuildInputs = [ pkgs.patch ];
          }
          ''
            cp -r ${pluginSource} $out
            chmod -R u+w $out
            patch -d $out -p1 < ${./files/hindsight-fallback-bank.patch}
          '';

      server = ws.script {
        name = "hindsight-server";
        inputs = [
          pkgs.coreutils
          pkgs.mise
        ]
        ++ lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.util-linux;
        file = ./files/hindsight-server.sh;
        prelude = ''
          project=${./hindsight}
          port=${toString port}
          database=pg0://hindsight-workstation
          ca_bundle=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
        '';
      };

      # the env file gate, then the start: one line per outcome
      start = starter: ''
        hsEnv="''${XDG_CONFIG_HOME:-$HOME/.config}/hindsight/llm.env"
        if [ ! -r "$hsEnv" ]; then
          echo "workstation: hindsight server waits for $hsEnv (HINDSIGHT_API_LLM_PROVIDER, HINDSIGHT_API_LLM_API_KEY, HINDSIGHT_API_LLM_MODEL) — then: workstation apply"
        else
          ${starter}
        fi
      '';
      systemctl = "${pkgs.systemd}/bin/systemctl";
    in
    ws.capability [ "agent" "memory" ] {
      description = "agent memory: a Hindsight server, local or remote, and its OpenCode client";
      options = {
        mode = lib.mkOption {
          type = lib.types.enum [
            "local"
            "remote"
          ];
          default = "local";
          description = "Where the Hindsight server runs: `local` serves one on 127.0.0.1, `remote` connects to `url`.";
        };
        url = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "https://server.example.ts.net/hindsight";
          description = "The remote Hindsight server; the `remote` mode needs it.";
        };
        expose = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Serve the local server to the tailnet at `https://<node>.<tailnet>.ts.net/hindsight`, through the network domain.";
        };
        fallbackBankId = lib.mkOption {
          type = lib.types.nonEmptyStr;
          default = "coding-agent::home";
          example = "coding-agent::home";
          description = "The Hindsight bank for sessions outside a Git repository.";
        };
      };
      config = lib.mkMerge [
        {
          assertions = [
            {
              assertion = local || cfg.url != null;
              message = "workstation.agent.memory.url: the remote mode needs the server URL (workstation setup asks it)";
            }
          ];

          xdg.configFile."opencode/plugins/hindsight".source = plugin;
          home.file.".hindsight/coding-agent.json".text = builtins.toJSON {
            serverMode = "self-hosted";
            inherit apiUrl;
            autoUpdate = false;
            bankIdTemplate = "coding-agent::{gitProject}";
            fallbackBankId = cfg.fallbackBankId;
            # rides the hindsight_search_pages description, present every turn
            toolGuideExtra = "Plan from memory: search and read the pages before planning, capture the initiative once a plan is approved, record corrections when memory disagrees with the code.";
          };
        }

        # the standing guidance in OpenCode's system prompt, independent of
        # whether the plugin's own guide reached the session
        (ws.whenOn [ "agent" "opencode" ] {
          programs.opencode.settings.instructions = [ "${./files/hindsight-guidance.md}" ];
        })

        (lib.mkIf (local && cfg.expose) (
          ws.requireOn "network" "workstation.agent.memory.expose: serves the local server through the network domain — mode local and `workstation add network`"
        ))

        (lib.mkIf (local && cfg.expose) (
          ws.whenOn "network" {
            workstation.network.serve.hindsight = {
              path = "/hindsight";
              target = "http://127.0.0.1:${toString port}";
            };
          }
        ))

        (lib.mkIf (local && !isDarwin) {
          systemd.user.services.hindsight-server = {
            Unit = {
              Description = "Hindsight memory server";
              ConditionPathExists = "%E/hindsight/llm.env";
            };
            Service = {
              ExecStart = "${server}/bin/hindsight-server";
              Restart = "on-failure";
              RestartSec = 30;
            };
            Install.WantedBy = [ "default.target" ];
          };
          home.activation.hindsightServer = lib.hm.dag.entryAfter [ "reloadSystemd" ] (start ''
            if ${systemctl} --user show-environment >/dev/null 2>&1 &&
              ! ${systemctl} --user is-active --quiet hindsight-server.service; then
              run ${systemctl} --user start hindsight-server.service ||
                echo "workstation: hindsight server failed to start — journalctl --user -u hindsight-server"
            fi
          '');
        })

        (lib.mkIf (local && isDarwin) {
          launchd.agents.hindsight-server = {
            enable = true;
            config = {
              ProgramArguments = [ "${server}/bin/hindsight-server" ];
              RunAtLoad = true;
              KeepAlive.SuccessfulExit = false;
              ThrottleInterval = 30;
              StandardOutPath = "${config.home.homeDirectory}/Library/Logs/hindsight-server.log";
              StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/hindsight-server.log";
            };
          };
          home.activation.hindsightServer = lib.hm.dag.entryAfter [ "setupLaunchAgents" ] (start ''
            run /bin/launchctl kickstart "gui/$(id -u)/org.nix-community.home.hindsight-server" >/dev/null 2>&1 || true
          '');
        })
      ];
    };
}
