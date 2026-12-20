#!/bin/sh
# The tailscaled guard gate: the real workstation-tailscaled over a scratch
# root (WORKSTATION_TAILSCALED_ROOT), a stubbed service manager and an
# unprivileged process whose `id` answers root.
# usage: tailscaled-ensure.sh <workstation-tailscaled> <the activation text>
#
# | # | case | holds |
# | 1 | on, the GC root unwritable | stops, names the rooting |
# | 2 | on, the reload after the unit write fails | stops, names the reload |
# | 3 | on, enable fails | stops, names the enable |
# | 4 | on, every mutation lands and the unit stays disabled | stops, names the convergence and the state |
# | 5 | off, disable fails | stops, names the disable, leaves the unit |
# | 6 | off, the removal fails | stops, names the removal |
# | 7 | off, the reload fails | stops, names the reload |
# | 8 | a clean on, a clean off, no systemd, no root and no sudo | the unit and the GC root, both removed, two soft defers |
# | 9 | the ensure-tailscaled activation | carries no `|| true` |
#
# Every stopped case holds the exit code, the named mutation and the absence
# of a success line: a guard that reports success is the bug under test.
set -eu

ensure=$1
activation=$2
work=$(mktemp -d)
root=$work/root
unit=$root/etc/systemd/system/tailscaled.service
gcroot=$root/nix/var/nix/gcroots/workstation-tailscaled
trap 'chmod -R u+w "$root" 2>/dev/null || true; rm -rf "$work"' EXIT

fail() {
	printf 'tailscaled-ensure: FAIL — %s\n' "$1" >&2
	[ ! -s "$work/out" ] || sed 's/^/  out: /' "$work/out" >&2
	exit 1
}

# the package and the marker come from the script under test, never a second
# spelling of either
pkg=$(sed -n 's/^TAILSCALE_PKG=//p' "$ensure" | head -n 1)
marker=$(sed -n "s/^marker='\(.*\)'\$/\1/p" "$ensure" | head -n 1)
[ -n "$pkg" ] || fail 'the built script names no TAILSCALE_PKG'
[ -n "$marker" ] || fail 'the built script names no marker'

# a foreign tailscale install stops the provision before any mutation: the
# gate's host carries none
for p in dpkg-query pacman rpm snap; do
	! command -v "$p" >/dev/null 2>&1 || fail "$p answers on the gate PATH — a foreign install would stop the provision"
done

mkdir -p "$work/bin"
# the host service manager: every call logged, every answer and every
# failure read from the gate's flag files
cat >"$work/bin/systemctl" <<EOF
#!/bin/sh
echo "SYSTEMCTL: \$*" >>"$work/log"
case \$1 in
is-active) [ -e "$work/active" ] ;;
is-enabled) [ -e "$work/enabled" ] && [ ! -e "$work/never-enabled" ] ;;
disable)
	[ ! -e "$work/fail-disable" ] || exit 1
	rm -f "$work/enabled" "$work/active"
	echo 'Removed /etc/systemd/system/multi-user.target.wants/tailscaled.service.'
	;;
enable)
	[ ! -e "$work/fail-enable" ] || exit 1
	: >"$work/enabled"
	echo 'Created symlink /etc/systemd/system/multi-user.target.wants/tailscaled.service.'
	;;
daemon-reload) [ ! -e "$work/fail-daemon-reload" ] || exit 1 ;;
restart)
	[ ! -e "$work/fail-restart" ] || exit 1
	: >"$work/active"
	;;
*) exit 1 ;;
esac
EOF
# the activation's uid: root, or what a case stages instead
cat >"$work/bin/id" <<EOF
#!/bin/sh
cat "$work/uid"
EOF
# a re-exec belongs to a run the gate stages unprivileged, never to a root one
cat >"$work/bin/sudo" <<EOF
#!/bin/sh
echo "SUDO: \$*" >>"$work/log"
exit 1
EOF
cat >"$work/bin/uname" <<'EOF'
#!/bin/sh
echo Linux
EOF
chmod +x "$work/bin/systemctl" "$work/bin/id" "$work/bin/sudo" "$work/bin/uname"

# fresh [installed] — a scratch root with systemd running and nothing
# provisioned; `installed` stages the substrate unit, its GC root and an
# enabled, active service
fresh() {
	chmod -R u+w "$root" 2>/dev/null || true
	rm -rf "${root:?}"
	mkdir -p "$root/run/systemd/system" "$root/etc/systemd/system" "$root/nix/var/nix/gcroots"
	rm -f "$work/active" "$work/enabled" "$work/never-enabled" "$work/fail-disable" \
		"$work/fail-enable" "$work/fail-daemon-reload" "$work/fail-restart"
	printf '0\n' >"$work/uid"
	: >"$work/log"
	if [ "${1:-}" = installed ]; then
		printf '%s\n' "$marker" >"$unit"
		ln -sfn "$pkg" "$gcroot"
		: >"$work/enabled"
		: >"$work/active"
	fi
}

# run <on|off> — rc in $rc, the run's whole output in $work/out
run() {
	rc=0
	env PATH="$work/bin:$PATH" WORKSTATION_TAILSCALED_ROOT="$root" \
		"$ensure" "$1" >"$work/out" 2>&1 </dev/null || rc=$?
}

# says <case> <text> — the run names the text
says() {
	grep -qF -- "$2" "$work/out" || fail "$1: the output must name \"$2\""
}

# no_win <case> — the run claims no success
no_win() {
	for s in 'tailscaled running ' 'tailscaled stopped and removed' 'tailscaled already provisioned'; do
		! grep -qF -- "$s" "$work/out" || fail "$1: a stopped run must print no success line (\"$s\")"
	done
}

# 1
fresh
chmod 0555 "$root/nix/var/nix/gcroots"
run on
chmod 0755 "$root/nix/var/nix/gcroots"
[ "$rc" = 1 ] || fail "1: an unwritable GC root must stop the provision with rc 1 (rc $rc)"
says 1 'rooting the package'
no_win 1

# 2
fresh
: >"$work/fail-daemon-reload"
run on
[ "$rc" = 1 ] || fail "2: a failed reload must stop the provision with rc 1 (rc $rc)"
says 2 'reloading systemd'
no_win 2
[ -f "$unit" ] || fail '2: the reload the gate fails must be the one after the unit write'

# 3
fresh
: >"$work/fail-enable"
run on
[ "$rc" = 1 ] || fail "3: a failed enable must stop the provision with rc 1 (rc $rc)"
says 3 'enabling tailscaled.service'
no_win 3

# 4
fresh
: >"$work/never-enabled"
run on
[ "$rc" = 1 ] || fail "4: an unconverged provision must stop with rc 1 (rc $rc)"
says 4 'not converged'
says 4 "enabled no, active yes, unit ours yes, gcroot -> $pkg"
no_win 4

# 5
fresh installed
: >"$work/fail-disable"
run off
[ "$rc" = 1 ] || fail "5: a failed disable must stop the retraction with rc 1 (rc $rc)"
says 5 'disabling'
no_win 5
[ -f "$unit" ] || fail '5: a stopped retraction must leave the substrate unit'

# 6
fresh installed
chmod 0555 "$root/etc/systemd/system"
run off
chmod 0755 "$root/etc/systemd/system"
[ "$rc" = 1 ] || fail "6: a failed removal must stop the retraction with rc 1 (rc $rc)"
says 6 'removing'
no_win 6

# 7
fresh installed
: >"$work/fail-daemon-reload"
run off
[ "$rc" = 1 ] || fail "7: a failed reload must stop the retraction with rc 1 (rc $rc)"
says 7 'reloading systemd'
no_win 7

# 8 — the controls: a clean on, a clean off, and the soft outcomes
fresh
run on
[ "$rc" = 0 ] || fail "8: a clean provision must succeed (rc $rc)"
says 8 'tailscaled running '
grep -qF "$marker" "$unit" || fail '8: the provision must write the substrate unit under the root'
[ "$(readlink "$gcroot")" = "$pkg" ] || fail '8: the GC root must point at the package'
! grep -q 'Created symlink' "$work/out" || fail "8: systemctl's own stdout must stay out of the activation"
run off
[ "$rc" = 0 ] || fail "8: a clean retraction must succeed (rc $rc)"
says 8 'tailscaled stopped and removed'
[ ! -e "$unit" ] || fail '8: the retraction must remove the substrate unit'
[ ! -e "$gcroot" ] || fail '8: the retraction must remove the GC root'

fresh
rm -rf "${root:?}/run"
run on
[ "$rc" = 0 ] || fail "8: a host without systemd must defer with rc 0 (rc $rc)"
says 8 'systemd is not running here'

fresh
mv "$work/bin/sudo" "$work/sudo"
printf '1000\n' >"$work/uid"
run on
mv "$work/sudo" "$work/bin/sudo"
[ "$rc" = 0 ] || fail "8: an unprivileged activation without sudo must defer with rc 0 (rc $rc)"
says 8 'needs root'

# 9
! grep -qF '|| true' "$activation" ||
	fail "9: the ensure-tailscaled activation must not swallow the guard ($(cat "$activation"))"

printf 'tailscaled-ensure.sh: OK (the guarded mutations, the convergence, the soft outcomes, the activation)\n'
