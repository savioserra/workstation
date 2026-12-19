# The live proof driver: `workstation-e2e` runs INSIDE the container E2E's
# throwaway nix container (tests/nix/run-container.sh stages the boot home,
# then invokes this driver). Every step is asserted loud on the log the
# host script greps:
#
#   workstation-e2e: <step> ... ok / FAIL
#   workstation-e2e: OK             (the final marker run-container.sh greps)
#
# The apply step drives the workstation-switch driver with a prebuilt
# generation (WORKSTATION_SWITCH_HOME_GEN): the evaluation happened at build
# time inside the container, so the driver skips the build and runs the
# generation's teardowns, its activation (home files, unit files, the
# profile generation the receipt reads) and its activate routines, fully
# offline.
{
  lib,
  pkgs,
  writeShellScriptBin,
  self,
}:
let
  activation = self.checks.x86_64-linux.e2e-home;

  activationMinusGo = self.checks.x86_64-linux.e2e-minus-go-home;

  initTools = pkgs.symlinkJoin {
    name = "workstation-e2e-init-tools";
    paths = [
      pkgs.coreutils
      pkgs.gnused
      pkgs.gawk
      pkgs.diffutils
      pkgs.jq
    ];
  };
in
writeShellScriptBin "workstation-e2e" ''
  set -u

  home=/home/e2e
  export HOME=$home
  export PATH=/run/current-system/sw/bin:$PATH

  step() {
    echo "workstation-e2e: $1 ..."
  }

  pass() {
    echo "workstation-e2e: $1 ... ok"
  }

  fail() {
    echo "workstation-e2e: $1 ... FAIL: $2" >&2
    # The failure is the interesting data on a headless proof host: dump
    # the user unit dir to the log before dying.
    ls -la $home/.config/systemd/user/ "$home/.config/systemd/user/default.target.wants" 2>&1 | tail -12 >&2
    exit 1
  }

  # the substrate's own surface: the launcher shim dispatches
  # the home lane's packages land on the profile PATH; resolve through the
  # known profile locations too so the proof never bets on PATH shape
  find_client() {
    local bin
    bin=$(command -v "$1" 2>/dev/null || true)
    if [ -z "$bin" ]; then
      for bin in "$home/.nix-profile/bin/$1" "/etc/profiles/per-user/e2e/bin/$1" /run/current-system/sw/bin/"$1"; do
        [ -x "$bin" ] && { printf '%s\n' "$bin"; return 0; }
      done
      return 1
    fi
    printf '%s\n' "$bin"
  }
  step "launcher shim dispatch (help, usage, unknown verb)"
  shim_bin=$(find_client workstation) \
    || fail "launcher shim dispatch" "workstation is not staged"
  "$shim_bin" help >/dev/null 2>&1 \
    || fail "launcher shim dispatch" "workstation help failed"
  "$shim_bin" frobnicate >/dev/null 2>&1 &&
    fail "launcher shim dispatch" "an unknown verb must fail (exit 2)"
  rc=0
  "$shim_bin" frobnicate >/dev/null 2>&1 || rc=$?
  [ "$rc" = 2 ] \
    || fail "launcher shim dispatch" "unknown verb must exit 2 (got $rc)"
  pass "launcher shim dispatch"

  step "lazy-lock merge (the activation produced the live lock)"
  lock="$home/.config/nvim/lazy-lock.json"
  [ -s "$lock" ] \
    || fail "lazy-lock merge" "$lock was not seeded by the merge activation"
  PATH="${initTools}/bin:$PATH" jq -e 'type == "object" and length > 0' "$lock" >/dev/null 2>&1 \
    || fail "lazy-lock merge" "$lock is not a non-empty JSON object"
  pass "lazy-lock merge"

  step "tmux plane (the managed config; an isolated server parses it)"
  tconf="$home/.tmux.conf"
  [ -r "$tconf" ] \
    || fail "tmux plane" "$tconf missing"
  [ -L "$home/.config/tmux/tmux.conf" ] \
    || fail "tmux plane" "the XDG config symlink is missing"
  tmux_bin=$(find_client tmux) || fail "tmux plane" "tmux is not on PATH"
  # the server's run-shell resolves tmux by name (tmux2k): the client's dir on PATH
  PATH="$(dirname "$tmux_bin"):$PATH" "$tmux_bin" -L e2e-tmux -f "$tconf" new-session -d 'sleep 30' >/dev/null 2>&1 \
    || fail "tmux plane" "tmux refused the managed config"
  "$tmux_bin" -L e2e-tmux kill-server >/dev/null 2>&1 || true
  pass "tmux plane"

  step "pre-existing rc file moved aside by the first switch"
  grep -qx '# distro bashrc' "$home/.bashrc.hm-backup" 2>/dev/null \
    || fail "pre-existing rc file" "the distro .bashrc was not kept as .bashrc.hm-backup"
  [ -L "$home/.bashrc" ] \
    || fail "pre-existing rc file" ".bashrc is not the managed link"
  pass "pre-existing rc file moved aside by the first switch"

  step "shell init (the composition order: ble.sh, starship, direnv)"
  starship_line=$(grep -n 'starship init bash' "$home/.bashrc" | head -n 1 | cut -d: -f1)
  [ -n "$starship_line" ] \
    || fail "shell init" ".bashrc carries no starship init"
  blesh_line=$(grep -n 'blesh/ble.sh --attach=prompt' "$home/.bashrc" | head -n 1 | cut -d: -f1)
  [ -n "$blesh_line" ] && [ "$blesh_line" -lt "$starship_line" ] \
    || fail "shell init" "the ble.sh load does not precede the starship init"
  direnv_line=$(grep -n 'direnv.* hook bash' "$home/.bashrc" | head -n 1 | cut -d: -f1)
  [ -n "$direnv_line" ] && [ "$direnv_line" -gt "$starship_line" ] \
    || fail "shell init" "the bash direnv hook does not follow the starship init"
  pass "shell init"

  step "mise plane (the activation follows the direnv hook)"
  grep -q 'mise activate bash' "$home/.bashrc" \
    || fail "mise plane" ".bashrc carries no mise activation"
  grep -q 'mise activate zsh' "$home/.zshrc" \
    || fail "mise plane" ".zshrc carries no mise activation"
  mise_line=$(grep -n 'mise activate bash' "$home/.bashrc" | head -n 1 | cut -d: -f1)
  [ -n "$mise_line" ] && [ "$mise_line" -gt "$direnv_line" ] \
    || fail "mise plane" "the mise activation must follow the direnv hook"
  pass "mise plane"

  step "theme plane (the seeded pick, the switcher, the consumers' links follow it, the bar's click)"
  themes="$home/.local/share/workstation/themes"
  pick="$home/.local/state/workstation/theme/current"
  [ -L "$pick" ] \
    || fail "theme plane" "the activation seeded no pick at $pick"
  [ "$(readlink "$pick")" = "$themes/dark" ] \
    || fail "theme plane" "the seeded pick is not the default (dark): $(readlink "$pick")"
  wt=$(find_client workstation-theme) || fail "theme plane" "workstation-theme is not on PATH"
  # the file plane: a consumer's link follows the pick — what it resolves to
  # moves when the pick does (the theme tree's store names carry no path shape)
  theme_dark=$(readlink -f "$home/.config/opencode/themes/workstation.json" 2>/dev/null || true)
  [ -n "$theme_dark" ] \
    || fail "theme plane" "the theme consumer's link resolves to nothing"
  "$wt" light >/dev/null \
    || fail "theme plane" "workstation-theme light failed"
  [ "$("$wt" current)" = light ] \
    || fail "theme plane" "the pick did not move to light"
  theme_light=$(readlink -f "$home/.config/opencode/themes/workstation.json" 2>/dev/null || true)
  [ -n "$theme_light" ] && [ "$theme_light" != "$theme_dark" ] \
    || fail "theme plane" "the consumer link did not follow the pick ($theme_dark -> $theme_light)"
  rc=0
  "$wt" set nope 2>/dev/null || rc=$?
  [ "$rc" = 2 ] \
    || fail "theme plane" "an unknown theme must exit 2 (got $rc)"
  # the bar's switch: tmux2k's click handler on the switch's range flips the pick
  PATH="$(dirname "$tmux_bin"):$PATH" "$tmux_bin" -L e2e-click -f "$tconf" new-session -d 'sleep 60' \
    || fail "theme plane" "no tmux server for the switch click"
  click_sock=$("$tmux_bin" -L e2e-click display -p '#{socket_path}')
  TMUX="$click_sock,0,0" PATH="$(dirname "$tmux_bin"):$PATH" \
    "$home/.tmux/plugins/tmux2k/lib/popup_handler.sh" left 0 160 'user|theme-switch' \
    || fail "theme plane" "the switch's click handler failed"
  i=0
  while [ "$("$wt" current)" != dark ] && [ $i -lt 40 ]; do
    sleep 0.25
    i=$((i + 1))
  done
  "$tmux_bin" -L e2e-click kill-server >/dev/null 2>&1 || true
  [ "$("$wt" current)" = dark ] \
    || fail "theme plane" "a click on the bar's switch did not flip light to dark"
  "$wt" toggle >/dev/null \
    || fail "theme plane" "workstation-theme toggle failed"
  [ "$("$wt" current)" = light ] \
    || fail "theme plane" "the toggle did not flip dark back to light"
  "$wt" light >/dev/null \
    || fail "theme plane" "workstation-theme light failed"
  pass "theme plane"

  step "terminal colors (the program paints only a terminal it owns)"
  prog=$(grep -o '/nix/store/[^ ]*/bin/workstation-terminal-colors' "$home/.bashrc" | head -n 1)
  [ -n "$prog" ] \
    || fail "terminal colors" "the shell init carries no terminal-colors program"
  out=$("$prog")
  [ -z "$out" ] \
    || fail "terminal colors" "the program painted a terminal it does not own (no tty)"
  # a pane's terminal: the program paints it
  PATH="$(dirname "$tmux_bin"):$PATH" "$tmux_bin" -L e2e-tc -f "$tconf" new-session -d -x 120 -y 20 'bash --norc -i' \
    || fail "terminal colors" "no tmux session for the terminal-colors pane"
  tc_pane=$("$tmux_bin" -L e2e-tc list-panes -F '#{pane_id}' | head -n 1)
  # this step's capture replaces whatever pipe the pane has
  "$tmux_bin" -L e2e-tc pipe-pane -t "$tc_pane" 'cat > /tmp/e2e-term-colors.out'
  "$tmux_bin" -L e2e-tc send-keys -t "$tc_pane" -l "$prog"
  "$tmux_bin" -L e2e-tc send-keys -t "$tc_pane" Enter
  i=0
  while [ $i -lt 40 ]; do
    grep -aq ']11;#' /tmp/e2e-term-colors.out 2>/dev/null && break
    sleep 0.25
    i=$((i + 1))
  done
  tc_pipe=$(PATH="$(dirname "$tmux_bin"):$PATH" "$tmux_bin" -L e2e-tc display -p -t "$tc_pane" '#{pane_pipe}' 2>/dev/null || echo gone)
  "$tmux_bin" -L e2e-tc kill-server >/dev/null 2>&1 || true
  grep -aq ']11;#' /tmp/e2e-term-colors.out 2>/dev/null \
    || fail "terminal colors" "the program painted no background sequence in a pane's terminal (capture $(wc -c </tmp/e2e-term-colors.out 2>/dev/null || echo 0) bytes; the pick's file resolves to $(readlink -f "$home/.config/workstation/terminal-colors" 2>/dev/null || echo nothing); pane pipe $tc_pipe)"
  pass "terminal colors"

  step "prompt context in the pane border (the publisher sets the pane option, the border renders it, the status survives)"
  ctx_dir="$home/e2e-context"
  mkdir -p "$ctx_dir"
  # inside tmux: a real interactive bash on the deployed rc
  PATH="$(dirname "$tmux_bin"):$PATH" "$tmux_bin" -L e2e-ctx -f "$tconf" new-session -d -x 160 -y 30 -c "$ctx_dir" \
    "env SSH_CONNECTION=e2e bash -i" \
    || fail "prompt context" "no tmux session for the pane shell"
  ctx_pane=$("$tmux_bin" -L e2e-ctx list-panes -F '#{pane_id}' | head -n 1)
  ctx=""
  i=0
  while [ $i -lt 120 ]; do
    ctx=$("$tmux_bin" -L e2e-ctx show-options -pqv -t "$ctx_pane" @workstation-context 2>/dev/null || true)
    [ -n "$ctx" ] && break
    sleep 0.5
    i=$((i + 1))
  done
  "$tmux_bin" -L e2e-ctx send-keys -t "$ctx_pane" -l 'false'
  "$tmux_bin" -L e2e-ctx send-keys -t "$ctx_pane" Enter
  sleep 2
  screen=$("$tmux_bin" -L e2e-ctx capture-pane -p -J -t "$ctx_pane" 2>/dev/null || true)
  border=$("$tmux_bin" -L e2e-ctx display -p -t "$ctx_pane" '#{E:pane-border-format}' 2>/dev/null || true)
  "$tmux_bin" -L e2e-ctx kill-server >/dev/null 2>&1 || true
  [ -n "$ctx" ] \
    || fail "prompt context" "the pane published no @workstation-context"
  case "$border" in
    *"$ctx"*) ;;
    *) fail "prompt context" "the pane border does not render the published context" ;;
  esac
  case "$screen" in
    *'✗ 1'*) ;;
    *) fail "prompt context" "the exit segment lost the status behind the publish hook: $screen" ;;
  esac
  pass "prompt context in the pane border"

  step "init capture live (placeholders fill, settings survive, the re-init is byte-identical)"
  initlive=/tmp/ws-init
  mkdir -p "$initlive"
  cp -a /workstation/. "$initlive/"
  chmod -R u+w "$initlive"
  mkdir -p "$initlive/hosts/local"
  printf '%s\n' '{"host":"TEMPLATE","user":"TEMPLATE","home":"/home/TEMPLATE","settings":{"workstation":{"foundation":{"shell":{"extras":"stty -ixon"}}}}}' \
    >"$initlive/hosts/local/machine.json"
  init_path=${initTools}/bin:$PATH
  out=$(PATH="$init_path" WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE="$initlive" "$shim_bin" init) \
    || fail "init capture live" "init on the template fixture failed"
  printf '%s' "$out" | grep -q 'machine captured' \
    || fail "init capture live" "the capture must say it captured"
  grep -q TEMPLATE "$initlive/hosts/local/machine.json" \
    && fail "init capture live" "init must fill every placeholder"
  detected_host=$(PATH="$init_path" uname -n | cut -d. -f1)
  m() { PATH="$init_path" jq -r "$1" "$initlive/hosts/local/machine.json"; }
  [ "$(m .host)" = "$detected_host" ] || fail "init capture live" "init must capture the detected host ($detected_host)"
  [ "$(m .user)" = e2e ] || fail "init capture live" "init must capture the detected user (e2e)"
  [ "$(m .home)" = /home/e2e ] || fail "init capture live" "init must capture the detected home (/home/e2e)"
  [ "$(m .system)" = x86_64-linux ] || fail "init capture live" "init must capture the system"
  [ "$(m .settings.workstation.foundation.shell.extras)" = 'stty -ixon' ] \
    || fail "init capture live" "the settings must survive the capture"
  cp "$initlive/hosts/local/machine.json" "$initlive/machine.converged"
  out=$(PATH="$init_path" WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE="$initlive" "$shim_bin" init) \
    || fail "init capture live" "the converged re-init failed"
  printf '%s' "$out" | grep -q 'already captured' \
    || fail "init capture live" "the converged re-init must say so"
  PATH="$init_path" cmp -s "$initlive/machine.converged" "$initlive/hosts/local/machine.json" \
    || fail "init capture live" "a converged re-init must leave the file byte-identical"
  rm -rf "$initlive"
  pass "init capture live (placeholders fill, settings survive, the re-init is byte-identical)"

  step "selection verbs live (a writable checkout copy: selected, add, dedup, refusals)"
  live=/tmp/ws-live
  mkdir -p "$live"
  cp -a /workstation/. "$live/"
  chmod -R u+w "$live"
  mkdir -p "$live/hosts/local"
  cp "$live/hosts/template/machine.json" "$live/hosts/local/"
  go_flag() { PATH="$init_path" jq -r '.settings.workstation.languages.go.enable // "unset"' "$live/hosts/local/machine.json"; }
  WORKSTATION_FLAKE=$live WORKSTATION_NO_APPLY=1 "$shim_bin" selected \
    | grep -o '"languages/go":{[^}]*}' | grep -q '"state":"off"' \
    || fail "selection verbs live" "selected must answer the template's off row for languages/go"
  WORKSTATION_FLAKE=$live WORKSTATION_NO_APPLY=1 "$shim_bin" add languages/go >/dev/null \
    || fail "selection verbs live" "add languages/go failed"
  [ "$(go_flag)" = true ] || fail "selection verbs live" "add did not set the flag in the machine file"
  WORKSTATION_FLAKE=$live WORKSTATION_NO_APPLY=1 "$shim_bin" selected \
    | grep -o '"languages/go":{[^}]*}' | grep -q '"state":"on"' \
    || fail "selection verbs live" "selected must answer on after the add (the report must read the dirty tree)"
  sel_out=$(WORKSTATION_FLAKE=$live WORKSTATION_NO_APPLY=1 "$shim_bin" add languages/go) \
    || fail "selection verbs live" "the repeated add must succeed"
  printf '%s' "$sel_out" | grep -q 'already selected' \
    || fail "selection verbs live" "a repeated add must say so"
  sel_out=$(WORKSTATION_FLAKE=$live WORKSTATION_NO_APPLY=1 "$shim_bin" add foundation 2>&1) \
    && fail "selection verbs live" "add foundation must refuse"
  printf '%s' "$sel_out" | grep -q 'baseline — always on' \
    || fail "selection verbs live" "the baseline refusal must say so"
  WORKSTATION_FLAKE=$live WORKSTATION_NO_APPLY=1 "$shim_bin" remove languages/go >/dev/null \
    || fail "selection verbs live" "remove languages/go failed"
  [ "$(go_flag)" = unset ] || fail "selection verbs live" "the removed flag must leave the file"
  unset shim_bin
  pass "selection verbs live (a writable checkout copy: selected, add, dedup, refusals)"

  step "the pubsub bus (the generation's units, started by hand: no systemd in the lane)"
  bus_unit="${activationMinusGo}/home-files/.config/systemd/user/workstation-pubsub.service"
  [ -r "$bus_unit" ] \
    || fail "the pubsub bus" "$bus_unit is missing from the generation"
  bus_exec=$(${initTools}/bin/sed -n 's/^ExecStart=//p' "$bus_unit" | head -n 1)
  [ -n "$bus_exec" ] \
    || fail "the pubsub bus" "the unit carries no ExecStart"
  export XDG_RUNTIME_DIR="$home/.runtime"
  mkdir -p "$XDG_RUNTIME_DIR/workstation" "$home/.state" "$home/.cache"
  bus_cmd=''${bus_exec//%t/$XDG_RUNTIME_DIR}
  bus_cmd=''${bus_cmd//%S/$home/.state}
  XDG_STATE_HOME="$home/.state" bash -c "$bus_cmd" >"$home/.cache/e2e-bus.log" 2>&1 &
  bus_pid=$!
  for _ in $(seq 1 100); do
    [ -S "$XDG_RUNTIME_DIR/workstation/pubsub.sock" ] && break
    sleep 0.1
  done
  [ -S "$XDG_RUNTIME_DIR/workstation/pubsub.sock" ] \
    || fail "the pubsub bus" "the socket never appeared ($(tail -n 3 "$home/.cache/e2e-bus.log" 2>/dev/null))"
  # the tmux theme consumer: a unit of its own, attached to the bus
  theme_unit="${activationMinusGo}/home-files/.config/systemd/user/workstation-pubsub-tmuxTheme.service"
  [ -r "$theme_unit" ] \
    || fail "the pubsub bus" "$theme_unit is missing from the generation"
  theme_exec=$(${initTools}/bin/sed -n 's/^ExecStart=//p' "$theme_unit" | head -n 1)
  theme_cmd=''${theme_exec//%t/$XDG_RUNTIME_DIR}
  bash -c "$theme_cmd" >"$home/.cache/e2e-theme-consumer.log" 2>&1 &
  theme_pid=$!
  pass "the pubsub bus"

  step "apply-driven switch (the removal apply: go deselected, next generation)"
  staged_switch=$(find_client workstation-switch) \
    || fail "apply-driven switch" "the staged switch driver is not on PATH"
  routines_log="$home/.cache/e2e-routines.log"
  rm -f "$routines_log"
  # a running server on a bare config: the apply's reload sources the managed one
  PATH="$(dirname "$tmux_bin"):$PATH" "$tmux_bin" -f /dev/null new-session -d 'sleep 600' \
    || fail "apply-driven switch" "no tmux server on the default socket"
  switch_out=$(WORKSTATION_SWITCH_HOME_GEN="${activationMinusGo}" "$staged_switch" apply) \
    || fail "apply-driven switch" "the driver failed (teardown, switch or receipt)"
  pass "apply-driven switch (the removal apply: go deselected, next generation)"

  step "the running tmux server follows the apply (the managed config sourced)"
  # the consumer sources the config after the switch returns: a bounded wait
  live_border=""
  for _ in $(seq 1 50); do
    live_border=$("$tmux_bin" show-options -gv pane-border-status 2>/dev/null || true)
    [ "$live_border" = top ] && break
    sleep 0.1
  done
  "$tmux_bin" kill-server >/dev/null 2>&1 || true
  [ "$live_border" = top ] \
    || fail "the running tmux server follows the apply" "the server carries '$live_border' as its pane-border-status, not the managed config's ($(tail -n 3 "$home/.cache/e2e-theme-consumer.log" 2>/dev/null))"
  pass "the running tmux server follows the apply (the pick published, the bus dispatched, the consumer sourced)"
  kill "$theme_pid" "$bus_pid" >/dev/null 2>&1 || true

  step "routines on the switch (the outgoing teardown before the activation, the incoming activate routine after)"
  [ -r "$routines_log" ] || fail "routines on the switch" "no routine ran (no $routines_log)"
  grep -qx "teardown e2eGone ${activation}" "$routines_log" \
    || fail "routines on the switch" "the e2eGone teardown did not run against the live boot generation: $(head -n 1 "$routines_log")"
  grep -q '^teardown e2eKept' "$routines_log" \
    && fail "routines on the switch" "the e2eKept teardown ran though its owner stays on"
  grep -qx 'activate minus-go' "$routines_log" \
    || fail "routines on the switch" "the incoming generation's activate routine did not run"
  grep -qx 'activate boot' "$routines_log" \
    && fail "routines on the switch" "the outgoing generation's activate routine ran"
  [ "$(tail -n 1 "$routines_log")" = 'activate minus-go' ] \
    || fail "routines on the switch" "the activate routine must run after the teardown"
  printf '%s' "$switch_out" | grep -q 'routine e2eGone (teardown)' \
    || fail "routines on the switch" "the driver did not report the teardown"
  rm -f "$routines_log"
  pass "routines on the switch (the outgoing teardown before the activation, the incoming activate routine after)"

  step "the removal: the managed-path prune took the deselected capability's file"
  # the rendered plugin file leaves with its selection: the previous
  # generation deployed go.lua, this tree drops it — the editor deploy's
  # managed-path prune must take it from the live tree
  [ ! -e "$home/.config/nvim/lua/languages/plugins/go.lua" ] \
    || fail "the removal" "the go plugin module survived the go-deselected apply (the managed-path prune died)"
  pass "the removal: the managed-path prune took the deselected capability's file"

  step "the theme pick survives the apply"
  [ "$("$wt" current)" = light ] \
    || fail "the theme pick survives the apply" "the apply moved the pick to $("$wt" current)"
  pass "the theme pick survives the apply"

  step "shell lane: the operator extras close the rc files, the editor env speaks in a login shell"
  command -v bash >/dev/null 2>&1 \
    || fail "shell lane" "bash is absent — the login-shell editor-env smoke cannot run"
  for rc in .bashrc .zshrc; do
    last_line=$(grep -v '^[[:space:]]*$' "$home/$rc" | tail -n 1)
    [ "$last_line" = "stty -ixon" ] \
      || fail "shell lane" "$rc does not end with the persona's extras line (last: '$last_line')"
  done
  EDITOR_smoke=$(HOME="$home" bash -lc 'printf %s "$EDITOR"') \
    || fail "shell lane" "a fresh login shell failed to start (the editor-env smoke died)"
  [ "$EDITOR_smoke" = nvim ] \
    || fail "shell lane" "a fresh login shell carries EDITOR='$EDITOR_smoke', expected nvim"
  pass "shell lane"

  # 4. the switch receipt: the driver's tail appended the generation line
  #    to the state tree's switch.log (the daemon journal is gone with the
  #    daemon)
  step "switch receipt in switch.log"
  # the fresh-host form: the first apply on a bare home receipts
  # "generation 1 applied (no prior generation)"; a re-apply receipts the
  # rollback-available form. Either way the generation line must exist —
  # the switch ran and the receipt closed it.
  grep -Eq "generation [0-9]+ applied \(" \
    "$home/.local/state/workstation/switch.log" 2>/dev/null \
    || fail "switch receipt" "no 'generation N applied' line in switch.log"
  pass "switch receipt in switch.log"

  # 5. the staged client: the launcher and the write driver, no repo copy
  step "staged client (launcher, switch driver, no flake snapshot)"
  [ ! -e "$home/.local/opt/workstation/flake" ] \
    || fail "staged client" "the generation still stages a flake snapshot"
  command -v workstation-switch >/dev/null 2>&1 \
    || [ -x "$home/.nix-profile/bin/workstation-switch" ] \
    || [ -x "/etc/profiles/per-user/e2e/bin/workstation-switch" ] \
    || fail "staged client" "the workstation-switch driver is not staged"
  pass "staged client (launcher, switch driver, no flake snapshot)"

  step "rollback lane (the previous generation, its activate routine)"
  rb_out=$("$staged_switch" rollback) \
    || fail "rollback lane" "workstation-switch rollback failed"
  PATH="$init_path" tail -n 1 "$home/.local/state/workstation/switch.log" | grep -Eq 'generation [0-9]+ applied \(' \
    || fail "rollback lane" "the rollback wrote no receipt line"
  grep -qx 'activate boot' "$routines_log" 2>/dev/null \
    || fail "rollback lane" "the rolled-back generation's activate routine did not run"
  grep -qx 'activate minus-go' "$routines_log" \
    && fail "rollback lane" "the outgoing generation's activate routine ran"
  grep -q '^teardown' "$routines_log" \
    && fail "rollback lane" "a teardown ran though the rolled-back generation keeps every outgoing owner on"
  pass "rollback lane (the previous generation, its activate routine)"

  echo "workstation-e2e: OK"
''
