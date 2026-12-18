# shellcheck shell=sh
# The hermes gateway's process tree, sourced by the agent's routines.
# | Function | Answers |
# | --- | --- |
# | `gateway_pid` | the running gateway's pid from `~/.hermes/gateway.pid`; empty when none runs |
# | `inside <pid>` | 0 when this shell runs in that process's tree |
gateway_pid() {
  gp=$(@jq@ -r 'if type == "object" then .pid else . end // empty' "$HOME/.hermes/gateway.pid" 2>/dev/null || true)
  if [ -n "$gp" ] && kill -0 "$gp" 2>/dev/null; then
    printf '%s\n' "$gp"
  fi
}

inside() {
  ip=$$
  while [ -n "$ip" ] && [ "$ip" -gt 1 ]; do
    [ "$ip" = "$1" ] && return 0
    ip=$(ps -o ppid= -p "$ip" 2>/dev/null | tr -d ' ')
  done
  return 1
}
