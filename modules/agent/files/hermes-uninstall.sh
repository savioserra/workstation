#!/bin/sh
# Uninstall hermes: the agent capability's teardown routine. The prelude
# sets `launcher` and sources the gateway's process-tree functions.
# | Case | Outcome |
# | --- | --- |
# | this switch inside the gateway's process tree | refused: exit 1 |
# | a runnable checkout (a clone or a linked worktree) with uncommitted changes, or one git cannot read | refused: exit 1 |
# | a runnable checkout | `hermes uninstall --yes`: the gateway service and processes, the wrappers, the caches, the checkout |
# | upstream tail scripts still running from the checkout | their process groups stopped |
# | a checkout remainder | removed |
# | every run | the launcher's bytecode cache, the gateway inputs stamp |
# | kept | `~/.hermes`: config, secrets, memories, sessions, profiles |
set -u
: "${launcher:?the prelude sets launcher}"
checkout="$HOME/.hermes/hermes-agent"

pid=$(gateway_pid)
if [ -n "$pid" ] && inside "$pid"; then
  echo "workstation: hermes uninstall refused — this switch runs inside the hermes gateway (pid $pid) the uninstall stops; from a shell outside it: workstation <verb>" >&2
  exit 1
fi

if [ -f "$checkout/hermes_cli/main.py" ]; then
  if [ -e "$checkout/.git" ]; then
    if ! changes=$(git -C "$checkout" status --porcelain 2>&1); then
      echo "workstation: hermes uninstall refused — git cannot read $checkout: $changes" >&2
      exit 1
    fi
    if [ -n "$changes" ]; then
      echo "workstation: hermes uninstall refused — $checkout carries uncommitted changes (git -C $checkout status); keep them elsewhere or discard them, then re-run the switch" >&2
      exit 1
    fi
  fi
  "$launcher" uninstall --yes </dev/null || exit 1
elif [ -e "$checkout" ]; then
  echo "workstation: hermes uninstall — $checkout holds no runnable hermes, the remainder removed"
else
  echo "workstation: hermes uninstall — no checkout at $checkout, the upstream uninstall skipped"
fi

# stragglers — process groups of the upstream tail scripts running from the checkout
self=$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')
stragglers() {
  ps -eo pgid=,args= 2>/dev/null | awk -v co="$checkout/hermes_cli/" -v self="$self" '
    (index($0, co "source_completion.py") || index($0, co "update_completion.py")) && $1 != self { print $1 }
  ' | sort -u
}
groups=$(stragglers)
if [ -n "$groups" ]; then
  for g in $groups; do kill -TERM -- "-$g" 2>/dev/null || true; done
  n=0
  while [ -n "$(stragglers)" ] && [ "$n" -lt 10 ]; do
    sleep 1
    n=$((n + 1))
  done
  for g in $(stragglers); do kill -KILL -- "-$g" 2>/dev/null || true; done
  [ -z "$(stragglers)" ] || sleep 1
  echo "workstation: hermes uninstall — stopped the tail scripts still running from $checkout"
fi

rm -rf "$checkout" \
  "${XDG_CACHE_HOME:-$HOME/.cache}/hermes-pycache" \
  "${XDG_STATE_HOME:-$HOME/.local/state}/workstation/hermes-gateway.inputs"
