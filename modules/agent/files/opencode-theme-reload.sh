#!/bin/sh
# The theme pick's reload for OpenCode: SIGUSR2 to this user's OpenCode TUIs,
# which re-read their custom themes (`themes/workstation.json`, the pick's link).
# | Process | Signalled |
# | --- | --- |
# | an OpenCode TUI: linux its SIGUSR2 caught (`SigCgt` bit 11); darwin an argv that is not a non-TUI subcommand | yes |
# | the background server, the pty daemon, any process not catching SIGUSR2 | never: the default action ends it |
set -u
read -r _envelope || exit 0
if [ -r /proc/self/status ]; then
	# shellcheck disable=SC3067 # the payload runs under bash (ws.script)
	for d in /proc/[0-9]*; do
		[ -O "$d" ] || continue
		# shellcheck disable=SC3045 # the payload runs under bash (ws.script)
		IFS= read -r -d '' argv0 <"$d/cmdline" 2>/dev/null || continue
		case ${argv0##*/} in
		opencode | .opencode-wrapped) ;;
		*) continue ;;
		esac
		mask=
		while IFS= read -r line; do
			case $line in
			SigCgt:*)
				mask=${line#SigCgt:}
				# shellcheck disable=SC3060 # the payload runs under bash (ws.script)
				mask=${mask//[[:space:]]/}
				break
				;;
			esac
		done <"$d/status" 2>/dev/null || continue
		[ -n "$mask" ] || continue
		[ $(((0x$mask >> 11) % 2)) = 1 ] || continue
		kill -USR2 "${d#/proc/}" 2>/dev/null || true
	done
	exit 0
fi

# Darwin has no /proc and no portable caught-signal mask: the TUI is the bare
# entrypoint (optional directory or flags) or `mini`; the background server
# and every CLI subcommand are excluded, and opencode-pty is not an opencode
# argv0.
[ "$(/usr/bin/uname -s)" = Darwin ] || exit 0
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
uid=$(/usr/bin/id -u)
set -f
/bin/ps -axww -o pid= -o uid= -o command= | while read -r pid owner cmd; do
	[ "$owner" = "$uid" ] || continue
	[ -n "$pid" ] || continue
	# shellcheck disable=SC2086 # command is the space-joined argv
	set -- $cmd
	case ${1##*/} in
	opencode | .opencode-wrapped) ;;
	*) continue ;;
	esac
	shift
	case ${1-} in
	serve | service | machine | pair | reload | debug | auth | mcp | plugin | models | stats | session | api | run | acp | upgrade | update | uninstall) continue ;;
	esac
	kill -USR2 "$pid" 2>/dev/null || true
done
