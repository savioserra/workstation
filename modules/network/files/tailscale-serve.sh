#!/bin/sh
# One HTTPS path on this node's tailnet name, proxying to a local server
# (`tailscale serve --set-path`). The prelude puts `tailscale` and `jq` on PATH.
# | Call | Effect |
# | --- | --- |
# | `on <path> <target>` | the path serves the target; quiet when it already does |
# | `off <path> <target>` | the path leaves when it serves the target; another target stays |
# | tailscaled down or logged out | the wait named, exit 0 |
# | a refused write | the fix named, exit 0 |
set -u
action=${1:?on or off}
path=${2:?the path}
target=${3:?the target}

if ! status=$(tailscale serve status --json 2>/dev/null); then
	echo "workstation: tailscale serve $path waits for a running, logged-in tailscaled"
	exit 0
fi
current=$(printf '%s\n' "${status:-null}" | jq -r --arg p "$path" '
	[(.Web // {}) | to_entries[] | select(.key | endswith(":443")) | .value.Handlers[$p].Proxy // empty]
	| first // ""')

case $action in
on)
	[ "$current" != "$target" ] || exit 0
	if tailscale serve --bg --https=443 --set-path="$path" "$target" >/dev/null 2>&1; then
		echo "workstation: tailscale serves $path -> $target"
	else
		echo "workstation: tailscale serve $path refused — sudo tailscale set --operator=\$USER, then workstation apply"
	fi
	;;
off)
	[ "$current" = "$target" ] || exit 0
	if tailscale serve --https=443 --set-path="$path" off >/dev/null 2>&1; then
		echo "workstation: tailscale serve $path removed"
	else
		echo "workstation: tailscale serve $path stays — tailscale serve --https=443 --set-path=$path off"
	fi
	;;
*)
	echo "usage: tailscale-serve on|off <path> <target>" >&2
	exit 2
	;;
esac
