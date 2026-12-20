# Managed by the workstation substrate — the network domain's tailscaled on
# a standalone linux leg (systemd, not NixOS; NixOS and darwin run the
# system module's services.tailscale).
#
#   workstation-tailscaled on    the substrate daemon
#   workstation-tailscaled off   retract the substrate daemon (the state stays)
#
# | Surface | Owner |
# | --- | --- |
# | `/etc/systemd/system/tailscaled.service` | the substrate unit (the marker line), rewritten each apply |
# | `/nix/var/nix/gcroots/workstation-tailscaled` | the GC root of the running package |
# | `/var/lib/tailscale` | the node state, never deleted |
#
# - Another tailscale install (a package, a snap, a foreign unit at the
#   substrate's path) is the operator's: the provision stops and names it.
# - Converged hosts need no root: the checks read world-readable state;
#   a change re-executes under sudo (non-interactive, or a prompt on a
#   terminal) and otherwise defers naming the exact command.
# - A privileged mutation that fails stops the activation: the substrate
#   never reports a daemon it did not land.
# - TAILSCALE_PKG (prepended by the build) is the tailscale package.
# - WORKSTATION_TAILSCALED_ROOT (a test seam, empty in a deployment) prefixes
#   the paths read and written — the unit, the GC root, `/etc/NIXOS` and
#   `/run/systemd/system`; the rendered unit keeps the node's own state and
#   socket paths.
set -u
# the host's service and package managers live outside an activation PATH
PATH=$PATH:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin
export PATH

root=${WORKSTATION_TAILSCALED_ROOT:-}
unit=$root/etc/systemd/system/tailscaled.service
marker='# managed by the workstation substrate (the network domain)'
gcroot=$root/nix/var/nix/gcroots/workstation-tailscaled
state_dir=/var/lib/tailscale
tailscaled=$TAILSCALE_PKG/bin/tailscaled

say() {
	printf 'workstation: tailscaled %s\n' "$*"
}

# must <label> <cmd …>: a mutation that has to land; a failure names it with
# the state the probes read (state_line, below) and stops the activation
must() {
	label=$1
	shift
	"$@" || {
		say "$label failed — $(state_line); fix it, then apply again"
		exit 1
	}
}

# quiet <cmd …>: the command's stdout dropped, its stderr kept — systemctl's
# symlink lines are noise, its refusals are not
quiet() {
	"$@" >/dev/null
}

want=${1:-}
case $want in
on | off) ;;
*)
	printf 'usage: workstation-tailscaled on|off\n' >&2
	exit 2
	;;
esac

[ "$(uname -s)" = Linux ] || exit 0
if [ -e "$root/etc/NIXOS" ]; then
	exit 0
fi

render() {
	cat <<EOF
$marker — rewritten by every apply
[Unit]
Description=Tailscale node agent (workstation substrate)
Documentation=https://tailscale.com/kb/
Wants=network-pre.target
After=network-pre.target NetworkManager.service systemd-resolved.service

[Service]
ExecStart=$tailscaled --state=$state_dir/tailscaled.state --socket=/run/tailscale/tailscaled.sock --port=41641
ExecStopPost=$tailscaled --cleanup
Restart=on-failure
RuntimeDirectory=tailscale
RuntimeDirectoryMode=0755
StateDirectory=tailscale
StateDirectoryMode=0700
CacheDirectory=tailscale
CacheDirectoryMode=0750
Type=notify

[Install]
WantedBy=multi-user.target
EOF
}

ours() {
	[ -f "$unit" ] && [ ! -L "$unit" ] && grep -qF "$marker" "$unit"
}

foreign_pkg() {
	# the package manager owning another tailscale install (empty: none)
	if command -v dpkg-query >/dev/null 2>&1 &&
		dpkg-query -W -f='${Status}' tailscale 2>/dev/null | grep -q 'install ok installed'; then
		echo apt
	elif command -v pacman >/dev/null 2>&1 && pacman -Q tailscale >/dev/null 2>&1; then
		echo pacman
	elif command -v rpm >/dev/null 2>&1 && rpm -q tailscale >/dev/null 2>&1; then
		echo rpm
	elif command -v snap >/dev/null 2>&1 && snap list tailscale >/dev/null 2>&1; then
		echo snap
	fi
}

converged() {
	ours && render | cmp -s - "$unit" && [ -z "$(foreign_pkg)" ] &&
		systemctl is-active -q tailscaled.service && systemctl is-enabled -q tailscaled.service &&
		[ "$(readlink "$gcroot" 2>/dev/null)" = "$TAILSCALE_PKG" ]
}

# yesno <probe …>: a probe's answer as a word
yesno() {
	if "$@" >/dev/null 2>&1; then printf yes; else printf no; fi
}

# state_line: what the probes read right now — the facts behind a stopped
# apply, in the order an operator checks them
state_line() {
	printf 'enabled %s, active %s, unit ours %s, gcroot -> %s' \
		"$(yesno systemctl is-enabled -q tailscaled.service)" \
		"$(yesno systemctl is-active -q tailscaled.service)" \
		"$(yesno ours)" \
		"$(readlink "$gcroot" 2>/dev/null || printf none)"
}

# --- the cheap answer: nothing to do needs no root ---------------------------
if [ "$want" = on ]; then
	if [ ! -d "$root/run/systemd/system" ]; then
		say "provision deferred — systemd is not running here (start the daemon by hand: $tailscaled)"
		exit 0
	fi
	if converged; then
		say "already provisioned ($("$TAILSCALE_PKG/bin/tailscale" version 2>/dev/null | head -n 1), substrate unit, active)"
		exit 0
	fi
elif ! ours; then
	exit 0
fi

if [ "$want" = on ]; then
	pm=$(foreign_pkg)
	if [ -n "$pm" ]; then
		say "provision stopped — the $pm package tailscale owns tailscaled; remove it (keep $state_dir), then apply again"
		exit 1
	fi
	if { [ -e "$unit" ] || [ -L "$unit" ]; } && ! ours; then
		say "provision stopped — $unit is not the substrate's; remove it, then apply again"
		exit 1
	fi
fi

if [ "$(id -u)" != 0 ]; then
	if command -v sudo >/dev/null 2>&1 && { sudo -n true 2>/dev/null || [ -t 0 ]; }; then
		exec sudo "$0" "$want"
	fi
	say "provision deferred — needs root; run: sudo $0 $want"
	exit 0
fi

if [ "$want" = off ]; then
	must 'disabling tailscaled.service' quiet systemctl disable --now tailscaled.service
	must 'removing the substrate unit and GC root' rm -f "$unit" "$gcroot"
	must 'reloading systemd' systemctl daemon-reload
	if ours || [ -e "$gcroot" ] || systemctl is-enabled -q tailscaled.service; then
		say "retraction incomplete — $(state_line); fix it, then apply again"
		exit 1
	fi
	say "stopped and removed (the substrate unit; the node state stays in $state_dir)"
	exit 0
fi

# --- the substrate daemon ----------------------------------------------------
must 'rooting the package' mkdir -p "${gcroot%/*}"
must 'rooting the package' ln -sfn "$TAILSCALE_PKG" "$gcroot"
changed=0
if ! ours || ! render | cmp -s - "$unit"; then
	tmp=$unit.workstation.$$
	if ! { render >"$tmp" && chmod 0644 "$tmp" && mv "$tmp" "$unit"; }; then
		say "writing $unit failed — $(state_line); fix it, then apply again"
		exit 1
	fi
	changed=1
	must 'reloading systemd' systemctl daemon-reload
fi
must 'enabling tailscaled.service' quiet systemctl enable tailscaled.service
if [ "$changed" = 1 ] || ! systemctl is-active -q tailscaled.service; then
	if ! systemctl restart tailscaled.service; then
		say 'start failed — journalctl -u tailscaled'
		exit 1
	fi
	changed=1
fi
# done is converged(), never a second definition of it
if ! converged; then
	say "provisioned but not converged — $(state_line)"
	exit 1
fi
if [ "$changed" = 1 ]; then
	say "running $("$TAILSCALE_PKG/bin/tailscale" version 2>/dev/null | head -n 1) (substrate unit; state $state_dir)"
else
	say 'already provisioned (substrate unit, active)'
fi
