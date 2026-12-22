# The tmux member: the multiplexer, the tmux2k status bar (a pinned
# plugin checkout — nixpkgs carries no package), the theme consumer, the
# pane border's prompt context and the server-skew routine.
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

      # tmux2k renders the status bar from its options. The plugin rides a
      # pinned checkout (the tree is scripts, no build) — one pin, one owner;
      # the workstation's own plugin (theme-switch) joins its plugins dir
      tmux2kSrc = pkgs.fetchFromGitHub {
        owner = "2KAbhishek";
        repo = "tmux2k";
        rev = "d8c5c2924c557835f984dd44eb71315b897bc4f5";
        hash = "sha256-++FpnS/N9OHGhWjnD/Q0Dhwd+S3wNRr7R9ArZKBwpwA=";
      };
      tmux2k = pkgs.runCommand "tmux2k-workstation" { nativeBuildInputs = [ pkgs.patch ]; } ''
        cp -r ${tmux2kSrc} $out
        chmod -R u+w $out
        patch -d $out -p1 < ${./files/tmux2k.patch}
        install -m 0755 ${./files/2k.tmux} $out/2k.tmux
        install -m 0755 ${./files/tmux2k-theme-switch.sh} $out/plugins/theme-switch.sh
      '';

      # the drain: tmux takes the terminal for its own prompt, so the
      # wrapper reads the reply and hands the terminal back
      drain = ''
        tmux() {
          command tmux "$@"
          local _rc=$?
          read -t 0.5 -r _ </dev/tty 2>/dev/null
          return $_rc
        }
      '';

      # the pane border's prompt context: starship's `tmux` profile, published
      # by each prompt of a pane's shell
      context = ws.script {
        name = "workstation-tmux-context";
        inputs = [
          config.programs.starship.package
          pkgs.tmux
          pkgs.gawk
          pkgs.coreutils
        ];
        prelude = "SGR_TO_TMUX=${./files/sgr-to-tmux.awk}\n";
        file = ./files/workstation-tmux-context.sh;
      };
      # in the background, after the direnv and mise hooks moved the
      # environment; the exit status passes through to the prompt
      publish = ''
        if [ -n "''${TMUX_PANE-}" ]; then
          ws_tmux_context() {
            local ws_rc=$?
            (${context}/bin/workstation-tmux-context </dev/null >/dev/null 2>&1 &)
            return $ws_rc
          }
        fi
      '';
      # user@host's host: the machine's canonical name; uname's short name
      # without one
      hostLabel =
        let
          host = config.workstation.machine.host;
        in
        if host != null && builtins.match "[A-Za-z0-9._-]+" host != null then host else "";

      # the pubsub side: the adapter publishes what the panes report and what
      # the server says, the render consumer draws it
      pkg = import ./package.nix { inherit pkgs; };
      # a pick re-reads the theme's tmux options in the running server and
      # redraws the bar: the theme file's options, then tmux2k in the
      # background; one tmux client call, and no server is started when none
      # runs; tmux with stdin off the tty: no terminfo load for $TERM, which
      # the darwin activation sets to unknown
      themeReload = pkgs.writeShellApplication {
        name = "workstation-tmux-theme-reload";
        runtimeInputs = [ pkgs.jq ];
        text = ''
          read -r envelope || exit 0
          THEME=$(printf '%s' "$envelope" | jq -r '.data.name // empty')
          [ -n "$THEME" ] || exit 0
          ${pkgs.tmux}/bin/tmux has-session \
            \; source-file "$HOME/.local/state/workstation/theme/current/tmux.conf" \
            \; run-shell -b "$HOME/.tmux/plugins/tmux2k/2k.tmux" </dev/null 2>/dev/null || true
        '';
      };
      notifyFlag = if config.workstation.terminal.tmux.notify then "1" else "0";
    in
    ws.capability [ "terminal" "tmux" ] {
      description = "the tmux multiplexer with the tmux2k status bar";
      default = true;
      options = {
        notify = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "The render consumer posts a terminal notification when a pane's record turns blocked, error or done and no client shows that pane.";
        };
      };
      config = lib.mkMerge [
        {
          home.packages = [
            pkgs.tmux
            pkg.adapter
          ];
          home.file = {
            ".tmux.conf".source = ./files/.tmux.conf;
            # the XDG config is a symlink to the managed one: a tmux that
            # reads the XDG path after ~/.tmux.conf must not pick up a
            # distribution or desktop default
            ".config/tmux/tmux.conf".source =
              config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.tmux.conf";
            ".tmux/plugins/tmux2k".source = tmux2k;
          };
        }
        {
          programs.bash.initExtra = lib.mkOrder 1970 drain;
          programs.zsh.initContent = lib.mkOrder 1970 drain;
        }
        {
          programs.bash.initExtra = lib.mkOrder 1995 ''
            ${publish}
            if [ -n "''${TMUX_PANE-}" ]; then
              PROMPT_COMMAND="''${PROMPT_COMMAND:+''${PROMPT_COMMAND};}ws_tmux_context"
            fi
          '';
          programs.zsh.initContent = lib.mkOrder 1995 ''
            ${publish}
            if [ -n "''${TMUX_PANE-}" ]; then
              precmd_functions+=(ws_tmux_context)
            fi
          '';
        }
        {
          workstation.theme = ws.whenOn "theme" {
            consumers.tmux = {
              file = "tmux.conf";
              render =
                t:
                let
                  p = t.palette;
                  light = t.appearance == "light";
                  canvas = if light then p.bg else "default";
                  ink = if light then p.text else "default";
                  # the theme's terminal colors in the panes, or the
                  # terminal's own
                  ansi =
                    if t.ansi == null then
                      "set -gwu pane-colours\n"
                    else
                      lib.concatStrings (lib.imap0 (i: c: "set -gw pane-colours[${toString i}] '${c}'\n") t.ansi);
                in
                ''
                  set -g window-style 'fg=${ink},bg=${canvas}'
                  set -g window-active-style 'fg=${ink},bg=${canvas}'
                  set -g popup-style 'fg=${ink},bg=${canvas}'
                  set -g popup-border-style 'fg=${p.chrome},bg=${canvas}'
                  set -g menu-style 'fg=${ink},bg=${canvas}'
                  set -g menu-selected-style 'fg=${p.selected_fg},bg=${p.selected_bg}'
                  set -g menu-border-style 'fg=${p.chrome},bg=${canvas}'
                  set -g @workstation-host-fg '${p.text}'
                  # the bar's background is the theme's own: the base and
                  # every segment's, so nothing in the bar stands out from
                  # the background color
                  ${ansi}set -g @tmux2k-bg-main '${p.bg}'
                  set -g @tmux2k-bg-alt '${p.bg}'
                  set -g @tmux2k-dark-blue '${p.bg}'
                  set -g @tmux2k-black '${p.bg}'
                  set -g @tmux2k-text '${p.bg}'
                  set -g @tmux2k-white '${p.inactive}'
                  set -g @tmux2k-gray '${p.chrome}'
                  set -g @tmux2k-dark-gray '${p.chrome}'
                  set -g @tmux2k-blue '${p.accent}'
                  set -g @tmux2k-light-blue '${p.accent}'
                  set -g @tmux2k-green '${p.ok}'
                  set -g @tmux2k-light-green '${p.ok}'
                  set -g @tmux2k-yellow '${p.warn}'
                  set -g @tmux2k-light-yellow '${p.warn}'
                  set -g @tmux2k-red '${p.err}'
                  set -g @tmux2k-light-red '${p.err}'
                  set -g @tmux2k-purple '${p.shortcut}'
                  set -g @tmux2k-light-purple '${p.shortcut}'
                  set -g @tmux2k-message-bg '${p.accent}'
                  set -g @tmux2k-message-fg '${p.bg}'
                  set -g @tmux2k-pane-border '${p.muted}'
                  set -g @tmux2k-pane-active-border '${p.accent}'
                  # the light/dark switch left of the session: a click flips the pick
                  set -g @tmux2k-left-plugins 'theme-switch session'
                  set -g @tmux2k-theme-switch-popup-type 'direct'
                  set -g @tmux2k-theme-switch-popup-cmd '${config.workstation.theme.program}/bin/workstation-theme toggle >/dev/null 2>&1'
                  # a segment's colors are <background> <foreground>, by option
                  # name: the background is the bar's, the accent moves to the
                  # text, and the powerline arrows vanish into the bar
                  set -g @tmux2k-theme-switch-colors 'bg_main purple'
                  set -g @tmux2k-session-colors 'bg_main green'
                  set -g @tmux2k-cpu-colors 'bg_main light_green'
                  set -g @tmux2k-ram-colors 'bg_main yellow'
                  set -g @tmux2k-time-colors 'bg_main light_blue'
                  # the window list: the current window's body is <foreground>
                  # on <background>, so the background name is the accent
                  set -g @tmux2k-window-list-colors 'blue bg_main'
                '';
            };
          };
        }
        {
          workstation.pubsub = ws.whenOn "theme" (
            ws.whenOn "pubsub" {
              consumers.tmuxTheme = {
                events = [ "theme.changed" ];
                kind = "exec";
                command = [ "${themeReload}/bin/workstation-tmux-theme-reload" ];
              };
            }
          );
        }
        {
          # the panes' reports and the server's state, read from the bus
          workstation.pubsub = ws.whenOn "pubsub" {
            consumers.tmux = {
              events = [
                "agent.*"
                "pane.*"
                "client.*"
                "tmux.*"
              ];
              kind = "stream";
              command = [
                "${pkg.render}/bin/workstation-tmux-render"
                "--notify"
                notifyFlag
              ];
            };
            publishers.tmux.types = [
              "agent.state"
              "pane.state"
              "client.state"
              "tmux.server"
            ];
          };

          # the adapter holds the control-mode connections and the hooks: a
          # switch moved the generation's binary, so the running one restarts
          systemd.user.services.workstation-tmux-adapter = ws.whenOn "pubsub" (
            lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
              Unit.Description = "the tmux pubsub adapter";
              Service = {
                ExecStart = lib.concatStringsSep " " [
                  "${pkg.adapter}/bin/workstation-tmux-adapter"
                  "run"
                  "--bus"
                  "%t/workstation/pubsub.sock"
                ];
                Environment = [ "WORKSTATION_HOST=${hostLabel}" ];
                Restart = "always";
                RestartSec = 1;
              };
              Install.WantedBy = [ "default.target" ];
            }
          );

          launchd.agents.workstation-tmux-adapter = ws.whenOn "pubsub" (
            lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
              enable = true;
              config = {
                ProgramArguments = [
                  "${pkg.adapter}/bin/workstation-tmux-adapter"
                  "run"
                  "--bus"
                  config.workstation.pubsub.socketPath
                  "--own"
                  "${config.xdg.stateHome}/workstation/tmux-adapter.sock"
                  "--state"
                  "${config.xdg.stateHome}/workstation/tmux-adapter"
                ];
                EnvironmentVariables = {
                  HOME = config.home.homeDirectory;
                  XDG_STATE_HOME = config.xdg.stateHome;
                  WORKSTATION_HOST = hostLabel;
                };
                RunAtLoad = true;
                KeepAlive = true;
                ThrottleInterval = 1;
                StandardOutPath = "${config.home.homeDirectory}/Library/Logs/workstation-tmux-adapter.log";
                StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/workstation-tmux-adapter.log";
              };
            }
          );

          workstation.routines.activate.tmuxAdapterRestart = ws.whenOn "pubsub" (
            lib.mkIf pkgs.stdenv.hostPlatform.isLinux ''
              if ${pkgs.systemd}/bin/systemctl --user is-active --quiet workstation-tmux-adapter.service 2>/dev/null; then
                ${pkgs.systemd}/bin/systemctl --user restart workstation-tmux-adapter.service >/dev/null 2>&1 || true
              fi
            ''
          );
        }
        {
          # the running server keeps serving after a switch moved the
          # generation's binary (a switch never restarts it): report the
          # skew, never restart — the server holds live sessions and the
          # restart stays the operator's
          workstation.routines.activate.tmuxServerSkew = ''
            srv_pid=$(ps -eo pid,comm | awk '$0 ~ /tmux: server/ {print $1; exit}')
            if [ -n "$srv_pid" ]; then
              srv_exe=$(readlink "/proc/$srv_pid/exe" 2>/dev/null || ps -o command= -p "$srv_pid" | awk '{print $1}')
              srv_ver=$(tmux display -p '#{version}' 2>/dev/null || echo '?')
              gen_ver=$(tmux -V 2>/dev/null || echo '?')
              gen_ver="''${gen_ver#tmux }"
              if [ "$srv_ver" = "$gen_ver" ]; then
                echo "workstation: tmux server check — current ($srv_ver at $srv_exe)"
              else
                echo "workstation: tmux server check — skew: running $srv_ver at $srv_exe, generation $gen_ver; your restart (the server holds live sessions)" >&2
              fi
            else
              echo "workstation: tmux server check — none running"
            fi
          '';
        }
      ];
    };
}
