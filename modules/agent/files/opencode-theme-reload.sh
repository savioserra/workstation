#!/bin/sh
# The theme pick's reload for OpenCode: SIGUSR2 to this user's OpenCode TUIs,
# which re-read their custom themes (`themes/workstation.json`, the pick's link).
# | Process | Signalled |
# | --- | --- |
# | an OpenCode TUI: its SIGUSR2 caught (`SigCgt` bit 11) | yes |
# | the background server, the pty daemon, any process not catching SIGUSR2 | never: the default action ends it |
set -u
cat >/dev/null
uid=$(id -u)
for d in /proc/[0-9]*; do
	[ "$(stat -c %u "$d" 2>/dev/null)" = "$uid" ] || continue
	argv0=$(tr '\0' '\n' <"$d/cmdline" 2>/dev/null | head -n1) || continue
	case ${argv0##*/} in
	opencode | .opencode-wrapped) ;;
	*) continue ;;
	esac
	mask=$(awk '/^SigCgt:/ { print $2 }' "$d/status" 2>/dev/null) || continue
	[ -n "$mask" ] || continue
	[ $(((0x$mask >> 11) % 2)) = 1 ] || continue
	kill -USR2 "${d#/proc/}" 2>/dev/null || true
done
