#!/bin/sh
# Orca's server on this host's tailnet address. The prelude sets `cli` (the
# Orca CLI), `port`, `tailscale` (its CLI), `xvfb` (Xvfb's bin dir on linux,
# empty on darwin).
# | Setting | Source |
# | --- | --- |
# | runtime | the app's own (`ORCA_SERVE_RUNTIME=electron`): the app opens windows of this process |
# | address | the tailnet IPv4, bound and advertised; none yet exits 1 for the service manager's restart |
# | PATH | the login shell's, Xvfb's last: the agents and terminals the server starts inherit it |
# | Chromium sandbox | off for root and under an AppArmor user-namespace restriction |
set -u
: "${cli:?the prelude sets cli}"
: "${port:?the prelude sets port}"
: "${tailscale:?the prelude sets tailscale}"
: "${xvfb?the prelude sets xvfb}"
[ -z "$xvfb" ] || PATH=$PATH:$xvfb
ip=$("$tailscale" ip -4 2>/dev/null | head -n 1)
if [ -z "$ip" ]; then
	echo "orca-server: no tailnet IPv4 address yet — tailscale status" >&2
	exit 1
fi
export ORCA_SERVE_RUNTIME=electron
if [ "$(uname -s)" = Linux ]; then
	if [ "$(id -u)" = 0 ] || [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" = 1 ]; then
		export ORCA_ELECTRON_NO_SANDBOX=1
	fi
fi
exec "$cli" serve --no-pairing --port "$port" --bind "$ip" --pairing-address "$ip" --json
