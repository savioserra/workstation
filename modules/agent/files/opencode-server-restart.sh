#!/bin/sh
# The OpenCode background server against the generation's inputs: the first
# TUI starts it and nothing else ever restarts it, so a moved package,
# plugin or setting reaches it only through its own in-place reload, which
# can drop a plugin whose path moved. `--switch` (the activate routine):
# restart when the inputs moved since the last restart, after a yes on the
# terminal; no terminal (a detached system switch) defers to this command.
# Bare: restart now. The prelude sets `want`, `unit`, `systemctl`.
: "${want:?the prelude sets want}"
: "${unit:?the prelude sets unit}"
: "${systemctl:?the prelude sets systemctl}"

state="${XDG_STATE_HOME:-$HOME/.local/state}/workstation"
stamp="$state/opencode-server.inputs"
record() {
	mkdir -p "$state" && printf '%s\n' "$want" >"$stamp"
}

# the servers this user runs: a TUI's child or the supervised unit
server_pids() {
	ps -axo pid=,uid=,command= | awk -v uid="$(id -u)" '
		$2 == uid && $0 ~ /opencode[^ ]* serve --service/ { print $1 }'
}

# inside <pid>: this process descends from it — a session of that server
# runs this switch, and stopping the server would stop the switch
inside() {
	p=$$
	while [ -n "$p" ] && [ "$p" -gt 1 ]; do
		[ "$p" = "$1" ] && return 0
		p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')
	done
	return 1
}

restart() {
	for pid in $pids; do
		kill "$pid" 2>/dev/null || true
	done
	n=0
	while [ -n "$(server_pids)" ] && [ "$n" -lt 20 ]; do
		sleep 0.5
		n=$((n + 1))
	done
	for pid in $(server_pids); do
		kill -9 "$pid" 2>/dev/null || true
	done
	# the supervised unit comes back on its own port; without one, the next
	# OpenCode launch starts a fresh server
	case "$unit" in
	systemd) "$systemctl" --user start opencode-server.service 2>/dev/null || true ;;
	launchd) launchctl kickstart "gui/$(id -u)/org.nix-community.home.opencode-server" >/dev/null 2>&1 || true ;;
	esac
	record
}

pids=$(server_pids | tr '\n' ' ')
pids=${pids% }

if [ "${1:-}" != --switch ]; then
	if [ -z "$pids" ]; then
		record
		echo "workstation: opencode server — none running"
		exit 0
	fi
	for pid in $pids; do
		if inside "$pid"; then
			echo "workstation: opencode server restart refused — this shell runs inside it (pid $pid); from a terminal outside OpenCode: workstation-opencode-restart" >&2
			exit 1
		fi
	done
	restart
	echo "workstation: opencode server restarted (was pid $pids)"
	exit 0
fi

if [ -z "$pids" ]; then
	record
	echo "workstation: opencode server — none running"
	exit 0
fi
if [ "$(cat "$stamp" 2>/dev/null)" = "$want" ]; then
	echo "workstation: opencode server — current (pid $pids)"
	exit 0
fi
for pid in $pids; do
	if inside "$pid"; then
		echo "workstation: opencode server restart deferred — its inputs moved, but this switch runs inside it (pid $pid); from a terminal outside OpenCode: workstation-opencode-restart" >&2
		exit 0
	fi
done
if ! { exec 3<>/dev/tty; } 2>/dev/null; then
	echo "workstation: opencode server restart deferred — its inputs moved and no terminal answers the confirmation; then: workstation-opencode-restart" >&2
	exit 0
fi
printf 'workstation: the opencode server (pid %s) runs older packages, plugins or settings — restart it now? Turns in progress stop; sessions stay. [y/N] ' "$pids" >&3
read -r answer <&3 || answer=
exec 3>&-
case "$answer" in
y | Y | yes | YES)
	restart
	echo "workstation: opencode server restarted — its inputs moved"
	;;
*)
	echo "workstation: opencode server restart declined — later: workstation-opencode-restart"
	;;
esac
