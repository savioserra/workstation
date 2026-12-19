#!/bin/sh
# The switch driver gate: the real workstation-switch over a scratch
# checkout, a stubbed nix and a staged home-manager profile.
# usage: switch-driver.sh <driver without a home plane> <driver with a stale home key>
#
# | # | case | holds |
# | 1 | the flake answers no home key, apply | refuses, builds nothing |
# | 2 | the flake answers no home key, update | refuses, the checkout stays |
# | 3 | stale baked key, apply | builds the flake's key, activates, receipts the commit |
# | 4 | update, origin ahead | the checkout fast-forwards, the build names the new HEAD, the lock stays origin's |
# | 5 | the build fails | the switch stops, nothing activates |
# | 6 | the flake answers no keys | the baked key builds |
# | 7 | no baked home key, the flake answers none | refuses |
# | 8 | update, a local commit origin lacks | refuses, the checkout stays, builds nothing |
# | 9 | update, no origin | switches at the checkout's commit |
# | 11 | system apply, the rebuild fails | the failure reaches the caller |
# | 12 | system apply | the detached runner waits, relays the receipt, exits with the switch's code |
# | 13 | a flake ref with quotes and spaces | reaches the rebuild verbatim |
# | 14 | apply | the outgoing teardowns whose owner the incoming manifest has off run before the activation; a renamed teardown and a key kept under another name do not run; the incoming activate routines after the receipt; a failed activate routine reports, the switch stands |
# | 15 | apply, a teardown fails | the switch stops before the activation, names the override; WORKSTATION_SKIP_TEARDOWN=1 switches |
# | 16 | apply, the incoming generation carries no routine tree | no teardown runs, the switch proceeds |
# | 17 | rollback | the previous generation's tree decides the teardowns, before its activation; its activate routines run |
# | 18 | system apply | the built toplevel's tree decides the teardowns, before the rebuild |
# | 19 | system rollback | the previous system generation's tree decides the teardowns, before the rebuild |
# | 20 | rollback, a PATH without awk | the previous generation resolves, its activate routines run |
# | 21 | rollback, no previous generation | stops before any teardown or activation |
# | 22 | apply, the owner turns off | its teardowns run, renamed or not |
# | 23 | apply, a key moves under its owner | the keyed teardown runs, the owner's others do not |
# | 24 | apply, the incoming generation carries no manifest | no teardown runs, the skip reports, the switch proceeds |
# | A | home apply, another switch holds the lock | refuses with 75, names the holder, builds nothing, tears nothing down, writes no receipt and no run file |
# | B | system apply, another switch holds the lock | refuses with 75 before the detach, launches no runner |
# | C | system apply while a home switch holds the lock | refuses: one lock spans both planes |
# | D | system apply, the waiting parent killed | the orphaned runner keeps the lock, a switch is refused until it ends, its run files carry its run alone |
# | E | two system applies | each run has its own log and rc, each parent relays its own run, no shared file survives |
# | F | update, origin ahead | the re-exec'd apply inherits the lock, never refusing itself |
# | G | the lock holder killed with SIGKILL | the lock is free, the next switch succeeds |
set -eu

nohome=$1
stale=$2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail() {
	printf 'switch-driver: FAIL — %s\n' "$1" >&2
	[ ! -s "$work/err" ] || sed 's/^/  stderr: /' "$work/err" >&2
	exit 1
}

g() {
	git -C "$work/co" -c user.name=gate -c user.email=gate@localhost "$@"
}

# fresh — a committed checkout, its machine file, a home profile at
# generation 3 over generation 2 and a system profile at 7 over 6; every
# generation carries the incoming routine tree (teardown: kept, broken;
# activate: probe, broken; the manifest: owners kept, fragile and net on,
# the served key under another name)
fresh() {
	rm -rf "${work:?}/co" "${work:?}/state" "${work:?}/gen" "${work:?}/gen2" "${work:?}/home" "${work:?}/origin.git" "${work:?}/other" "${work:?}/sys" "${work:?}/incoming"
	rm -f "${work:?}/slow" "${work:?}/rebuilding" "${work:?}/activating" "${work:?}/held" "${work:?}/release"
	mkdir -p "$work/co/hosts/local" "$work/gen" "$work/gen2" "$work/bin" "$work/home" "$work/state/nix/profiles" \
		"$work/incoming/teardown" "$work/incoming/activate"
	for r in teardown/kept teardown/broken activate/probe; do
		printf '#!/bin/sh\necho "ROUTINE: %s-incoming" >>"%s"\n' "${r%%/*}" "$work/log" >"$work/incoming/$r"
		chmod +x "$work/incoming/$r"
	done
	printf '#!/bin/sh\nexit 1\n' >"$work/incoming/activate/broken"
	incoming_manifest '["kept","fragile","net"]' '"serve /a http://a"' '"k"'
	chmod +x "$work/incoming/activate/broken"
	ln -s "$work/incoming" "$work/gen/workstation-routines"
	ln -s "$work/incoming" "$work/gen2/workstation-routines"
	cat >"$work/bin/nix-env" <<'EOF'
#!/bin/sh
echo "NIX-ENV: $*" >>"${0%/bin/*}/log"
[ "$1" = --profile ] || exit 0
p=$2
cur=$(readlink "$p")
for l in "$p"-*-link; do
	n=${l#"$p"-}
	n=${n%-link}
	case "$3" in
	--list-generations)
		if [ "${l##*/}" = "$cur" ]; then echo "   $n   (current)"; else echo "   $n"; fi
		;;
	--rollback)
		[ "${l##*/}" = "$cur" ] || ln -sfn "${l##*/}" "$p"
		;;
	esac
done
EOF
	chmod +x "$work/bin/nix-env"
	printf '%s\n' '{"host":"corrhos","user":"op","home":"/home/op","system":"x86_64-linux","settings":{}}' \
		>"$work/co/hosts/local/machine.json"
	printf '%s\n' '{"nodes":{"nixpkgs":{"locked":{"rev":"aaaaaaa1111"}}}}' >"$work/co/flake.lock"
	printf 'hosts/local/\n' >"$work/co/.gitignore"
	g init -q -b main
	g add -A
	g commit -q -m init
	head=$(g rev-parse HEAD)
	printf '#!/bin/sh\necho activate-ran >>"%s"\n' "$work/log" >"$work/gen/activate"
	printf '#!/bin/sh\necho activate2-ran >>"%s"\n' "$work/log" >"$work/gen2/activate"
	chmod +x "$work/gen/activate" "$work/gen2/activate"
	ln -s "$work/gen2" "$work/state/nix/profiles/home-manager-2-link"
	ln -s "$work/gen" "$work/state/nix/profiles/home-manager-3-link"
	ln -s home-manager-3-link "$work/state/nix/profiles/home-manager"
	mkdir -p "$work/sys"
	ln -s "$work/gen2" "$work/sys/system-6-link"
	ln -s "$work/gen" "$work/sys/system-7-link"
	ln -s system-7-link "$work/sys/system"
	flake_ref="git+file://$work/co?rev=$head"
	printf '#!/bin/sh\necho "REBUILD: $*" >>"%s"\n' "$work/log" >"$work/bin/nixos-rebuild"
	chmod +x "$work/bin/nixos-rebuild"
	: >"$work/log"
}

# incoming_manifest <on json> <servedAgain key json> <broken key json> —
# the incoming generation's manifest
incoming_manifest() {
	printf '{"on":%s,"teardown":{"kept":{"owner":"kept","key":null},"servedAgain":{"owner":"net","key":%s},"broken":{"owner":"fragile","key":%s}}}\n' \
		"$1" "$2" "$3" >"$work/incoming/manifest.json"
}

# with_origin — a bare origin at the checkout's commit, then one commit ahead
with_origin() {
	git clone -q --bare "$work/co" "$work/origin.git"
	g remote add origin "$work/origin.git"
	g fetch -q origin
	g branch -q --set-upstream-to=origin/main
	git clone -q "$work/origin.git" "$work/other"
	printf '%s\n' '{"nodes":{"nixpkgs":{"locked":{"rev":"ccccccc3333"}}}}' >"$work/other/flake.lock"
	git -C "$work/other" -c user.name=gate -c user.email=gate@localhost commit -q -am 'lock: origin'
	git -C "$work/other" push -q origin main
	ahead=$(git -C "$work/other" rev-parse HEAD)
}

# stub <ok|fail> [keys json] — nix: logs its arguments, rewrites the lock,
# answers a build and workstation.keys (no json: the eval fails)
stub() {
	if [ "$1" = ok ]; then build="echo $work/gen"; else build='exit 1'; fi
	rm -f "$work/keys"
	[ -z "${2:-}" ] || printf '%s\n' "$2" >"$work/keys"
	cat >"$work/bin/nix" <<EOF
#!/bin/sh
echo "NIX: \$*" >>"$work/log"
case "\$*" in
*"#workstation.keys"*) cat "$work/keys" 2>/dev/null || exit 1 ;;
"flake update"*) printf '%s\n' '{"nodes":{"nixpkgs":{"locked":{"rev":"bbbbbbb2222"}}}}' >"$work/co/flake.lock" ;;
build*) $build ;;
esac
EOF
	chmod +x "$work/bin/nix"
}

# drive_env <driver> <verb> [--system] — the gate's switch environment,
# exec'd: the calling subshell becomes the driver, so a backgrounded run's
# pid is the driver's own and a kill reaches the waiting parent itself
drive_env() {
	exec env -i PATH="$work/bin:$PATH" HOME="$work/home" USER=op XDG_STATE_HOME="$work/state" \
		WORKSTATION_SWITCH_SYSTEM_PROFILE="$work/sys/system" \
		WORKSTATION_SWITCH_FLAKE="$flake_ref" \
		WORKSTATION_SWITCH_MACHINE="$work/co/hosts/local" \
		WORKSTATION_SWITCH_CHECKOUT="$work/co" \
		"$@"
}

# drive <driver> <verb> [--system] — rc in \$rc, stdout in \$work/out, stderr in \$work/err
drive() {
	rc=0
	(drive_env "$@") >"$work/out" 2>"$work/err" </dev/null || rc=$?
}

# drive_bg <driver> <verb> [--system] — the same run in the background, its
# pid in \$parent, its output beside the foreground run's
drive_bg() {
	(drive_env "$@") >"$work/out.bg" 2>"$work/err.bg" </dev/null &
	parent=$!
}

state="$work/state/workstation"
lockfile="$state/switch.lock"

# await <path> <message> — the path appears, or the gate fails
await() {
	i=0
	while [ ! -e "$1" ]; do
		i=$((i + 1))
		[ "$i" -lt 600 ] || fail "$2"
		sleep 0.05
	done
}

# lock_free <message> — the lock carries no holder, or the gate fails
lock_free() {
	i=0
	while ! flock -n "$lockfile" -c true 2>/dev/null; do
		i=$((i + 1))
		[ "$i" -lt 600 ] || fail "$1"
		sleep 0.05
	done
}

# hold_lock — a background holder of the switch lock, its pid in \$holder;
# it blocks on a fifo with no child of its own, so the descriptor (and the
# lock with it) dies with the process however it is killed
hold_lock() {
	rm -f "$work/held" "$work/release"
	mkdir -p "$state"
	mkfifo "$work/release"
	(
		exec 9>>"$lockfile"
		flock -n 9 || exit 1
		printf 'GATE-HOLDER 1 apply home\n' >"$lockfile"
		: >"$work/held"
		read -r _ <"$work/release" || true
	) &
	holder=$!
	await "$work/held" "the gate holder never took $lockfile"
}

# release_lock — the holder returns from the fifo and exits
release_lock() {
	printf 'go\n' >"$work/release"
	wait "$holder" 2>/dev/null || true
	rm -f "$work/release"
}

# run_logs — this state dir's per-run driver logs, oldest id first
run_logs() {
	for f in "$state"/switch-driver.*.log; do
		if [ -e "$f" ]; then printf '%s\n' "$f"; fi
	done | sort
}

# no_run_files <message> — the state dir carries no per-run driver file
no_run_files() {
	for f in "$state"/switch-driver.*; do
		if [ -e "$f" ]; then fail "$1"; fi
	done
}

# slow_rebuild <marker> <sentinel> — a rebuild stub that reports it reached
# the rebuild and holds there while the sentinel lives
slow_rebuild() {
	: >"$2"
	cat >"$work/bin/nixos-rebuild" <<EOF
#!/bin/sh
echo "REBUILD: \$*" >>"$work/log"
echo "$1"
: >"$work/rebuilding"
while [ -e "$2" ]; do sleep 0.05; done
EOF
	chmod +x "$work/bin/nixos-rebuild"
	rm -f "$work/rebuilding"
}

logged() {
	grep -q -- "$1" "$work/log"
}

linux_keys='{"home":"op@corrhos","system":"corrhos"}'
darwin_keys='{"home":null,"system":"op@corrhos"}'

# 1
fresh
stub ok "$darwin_keys"
drive "$stale" apply
[ "$rc" = 2 ] || fail "1: a leg without a home plane must refuse apply with rc 2 (rc $rc)"
! logged '^NIX: build' || fail '1: a refused apply must build nothing'

# 2
fresh
stub ok "$darwin_keys"
drive "$stale" update
[ "$rc" = 2 ] || fail "2: a leg without a home plane must refuse update with rc 2 (rc $rc)"
[ "$(g rev-parse HEAD)" = "$head" ] || fail '2: a refused update must leave the checkout at its commit'
! logged '^NIX: \(build\|flake update\)' || fail '2: a refused update must neither bump the lock nor build'

# 3
fresh
stub ok "$linux_keys"
drive "$stale" apply
[ "$rc" = 0 ] || fail "3: apply over a stale baked key must succeed (rc $rc)"
logged 'homeConfigurations."op@corrhos"' || fail '3: the build must name the key the flake answers'
logged 'activate-ran' || fail '3: the built generation must activate'
grep -q "generation 3 applied .* at $head" "$work/state/workstation/switch.log" ||
	fail '3: the receipt must name the generation and the commit'

# 4
fresh
with_origin
stub ok "$linux_keys"
drive "$stale" update
[ "$rc" = 0 ] || fail "4: update must succeed (rc $rc)"
[ "$(g rev-parse HEAD)" = "$ahead" ] || fail '4: update must fast-forward the checkout to origin'
grep '^NIX: build' "$work/log" | grep -q "rev=$ahead" || fail '4: the build must name the new HEAD'
! grep '^NIX: build' "$work/log" | grep -q "rev=$head" || fail '4: the build must leave the previous HEAD'
! logged '^NIX: flake update' || fail '4: update must leave the lock to origin'
[ -z "$(g status --porcelain)" ] || fail '4: update must leave a clean checkout'

# 5
fresh
stub fail "$linux_keys"
drive "$stale" apply
[ "$rc" != 0 ] || fail '5: a failed build must fail the switch'
! logged 'activate-ran' || fail '5: a failed build must activate nothing'
! grep -q '/activate' "$work/err" || fail '5: a failed build must stop before the activate path'
! logged '^ROUTINE: teardown' || fail '5: a failed build must run no teardown'

# 6
fresh
stub ok
drive "$stale" apply
[ "$rc" = 0 ] || fail "6: apply must succeed on the baked key (rc $rc)"
logged 'homeConfigurations."old@key"' || fail '6: the baked key must build where the flake answers none'

# 7
fresh
stub ok
drive "$nohome" apply
[ "$rc" = 2 ] || fail "7: no home key anywhere must refuse apply with rc 2 (rc $rc)"

# 8
fresh
with_origin
printf 'local\n' >"$work/co/note"
g add note
g commit -q -m local
head=$(g rev-parse HEAD)
stub ok "$linux_keys"
drive "$stale" update
[ "$rc" = 1 ] || fail "8: update over a local commit must refuse with rc 1 (rc $rc)"
[ "$(g rev-parse HEAD)" = "$head" ] || fail '8: a refused update must leave the checkout at its commit'
! logged '^NIX: build' || fail '8: a refused update must build nothing'
grep -q 'git pull --rebase' "$work/err" || fail '8: the refusal must name the way out'

# 9
fresh
stub ok "$linux_keys"
drive "$stale" update
[ "$rc" = 0 ] || fail "9: update without an origin must succeed (rc $rc)"
grep '^NIX: build' "$work/log" | grep -q "rev=$head" || fail '9: the build must name the checkout commit'

# 11
fresh
stub ok "$linux_keys"
printf '#!/bin/sh\nexit 1\n' >"$work/bin/nixos-rebuild"
drive "$stale" apply --system
[ "$rc" != 0 ] || fail '11: a failed rebuild must fail the caller'
[ ! -e "$work/state/workstation/switch.log" ] || fail '11: a failed rebuild must receipt nothing'

# 12
fresh
stub ok "$linux_keys"
drive "$stale" apply --system
[ "$rc" = 0 ] || fail "12: a system apply through the detached runner must succeed (rc $rc)"
grep -q 'generation 7 applied' "$work/state/workstation/switch.log" || fail '12: the runner must receipt'

# 13
fresh
stub ok "$linux_keys"
flake_ref="git+file://$work/co?rev=$head&note=it's \"quoted\" \$HOME; true"
drive "$stale" apply --system
[ "$rc" = 0 ] || fail "13: a flake ref with shell characters must switch (rc $rc)"
grep -Fq "REBUILD: switch --flake $flake_ref#corrhos" "$work/log" || fail '13: the flake ref must reach the rebuild verbatim'

# line <pattern> — the first log line number matching, 0 when absent
line() {
	n=$(grep -n -- "$1" "$work/log" | head -n 1 | cut -d: -f1)
	echo "${n:-0}"
}

# 14
fresh
stub ok "$linux_keys"
drive "$stale" apply
[ "$rc" = 0 ] || fail "14: apply with routines must succeed (rc $rc)"
logged '^ROUTINE: teardown-gone$' || fail '14: an outgoing teardown the incoming tree lacks must run'
! logged '^ROUTINE: teardown-kept$' || fail '14: an outgoing teardown whose owner stays on must not run'
! logged '^ROUTINE: teardown-renamed$' || fail '14: a teardown the incoming tree lacks by name, its owner on, must not run'
! logged '^ROUTINE: teardown-served$' || fail '14: a keyed teardown whose key the incoming owner keeps under another name must not run'
[ "$(line '^ROUTINE: teardown-gone$')" -lt "$(line '^activate-ran$')" ] ||
	fail '14: the teardowns must run before the activation'
logged '^ROUTINE: activate-incoming$' || fail '14: the incoming activate routines must run'
! logged '^ROUTINE: activate-outgoing$' || fail '14: the outgoing activate routines must not run'
[ "$(line '^activate-ran$')" -lt "$(line '^ROUTINE: activate-incoming$')" ] ||
	fail '14: the activate routines must run after the activation'
grep -q 'routine broken (activate) FAILED' "$work/err" || fail '14: a failed activate routine must report'
grep -q 'generation 3 applied' "$work/state/workstation/switch.log" || fail '14: the receipt must land'

# 15
fresh
stub ok "$linux_keys"
incoming_manifest '["kept","fragile","net"]' '"serve /a http://a"' '"k2"'
drive "$stale" apply
[ "$rc" = 1 ] || fail "15: a failed teardown must stop the switch with rc 1 (rc $rc)"
! logged '^activate-ran$' || fail '15: a failed teardown must stop before the activation'
[ ! -e "$work/state/workstation/switch.log" ] || fail '15: a failed teardown must receipt nothing'
grep -q 'routine broken (teardown) FAILED.*WORKSTATION_SKIP_TEARDOWN=1' "$work/err" ||
	fail '15: the stop must name the teardown and the override'
: >"$work/log"
drive env WORKSTATION_SKIP_TEARDOWN=1 "$stale" apply
[ "$rc" = 0 ] || fail "15: WORKSTATION_SKIP_TEARDOWN=1 must switch (rc $rc)"
! logged '^ROUTINE: teardown' || fail '15: WORKSTATION_SKIP_TEARDOWN=1 must run no teardown'
logged '^activate-ran$' || fail '15: WORKSTATION_SKIP_TEARDOWN=1 must activate'

# 16
fresh
stub ok "$linux_keys"
rm "$work/gen/workstation-routines"
drive "$stale" apply
[ "$rc" = 0 ] || fail "16: apply into a generation without a routine tree must succeed (rc $rc)"
! logged '^ROUTINE: teardown' || fail '16: no teardown may run when the incoming generation carries no routine tree'
grep -q 'routine gone (teardown) skipped' "$work/out" || fail '16: the skipped teardowns must report'
logged '^activate-ran$' || fail '16: the switch must proceed'

# 17
fresh
stub ok "$linux_keys"
drive "$stale" rollback
[ "$rc" = 0 ] || fail "17: rollback must succeed (rc $rc)"
logged '^NIX-ENV: --profile .* --rollback' || fail '17: rollback must roll the home profile back'
logged '^ROUTINE: teardown-gone$' || fail '17: an outgoing teardown the previous generation lacks must run'
[ "$(line '^ROUTINE: teardown-gone$')" -lt "$(line '^NIX-ENV: --profile .* --rollback')" ] ||
	fail '17: the teardowns must run before the profile moves'
logged '^activate2-ran$' || fail '17: the previous generation must activate'
logged '^ROUTINE: activate-incoming$' || fail '17: the previous generation activate routines must run'
grep -q 'generation 2 applied' "$work/state/workstation/switch.log" || fail '17: the receipt must name the previous generation'

# 18
fresh
stub ok "$linux_keys"
drive "$stale" apply --system
[ "$rc" = 0 ] || fail "18: a system apply with routines must succeed (rc $rc)"
logged 'nixosConfigurations."corrhos".config.system.build.toplevel' || fail '18: the toplevel must build before the rebuild'
logged '^ROUTINE: teardown-gone$' || fail '18: an outgoing teardown the toplevel tree lacks must run'
[ "$(line '^ROUTINE: teardown-gone$')" -lt "$(line '^REBUILD: switch')" ] ||
	fail '18: the teardowns must run before the rebuild'
logged '^ROUTINE: activate-incoming$' || fail '18: the incoming activate routines must run'

# 19
fresh
stub ok "$linux_keys"
drive "$stale" rollback --system
[ "$rc" = 0 ] || fail "19: a system rollback with routines must succeed (rc $rc)"
logged '^ROUTINE: teardown-gone$' || fail '19: an outgoing teardown the previous system generation lacks must run'
[ "$(line '^ROUTINE: teardown-gone$')" -lt "$(line '^REBUILD: switch --rollback')" ] ||
	fail '19: the teardowns must run before the rebuild'

# 20
fresh
stub ok "$linux_keys"
noawk=$(printf '%s' "$PATH" | tr ':' '\n' | while read -r d; do [ -x "$d/awk" ] || printf '%s:' "$d"; done)
PATH="${noawk%:}" drive "$stale" rollback
[ "$rc" = 0 ] || fail "20: rollback without awk on PATH must succeed (rc $rc)"
logged '^ROUTINE: teardown-gone$' || fail '20: the previous generation must resolve without awk'
logged '^ROUTINE: activate-incoming$' || fail '20: the previous generation activate routines must run without awk'

# 21
fresh
stub ok "$linux_keys"
rm "$work/state/nix/profiles/home-manager-2-link"
drive "$stale" rollback
[ "$rc" = 1 ] || fail "21: rollback without a previous generation must stop with rc 1 (rc $rc)"
! logged '^ROUTINE: ' || fail '21: a stopped rollback must run no routine'
! logged '^NIX-ENV: --profile .* --rollback' || fail '21: a stopped rollback must leave the profile'
grep -q 'nothing to roll back to' "$work/err" || fail '21: the stop must say so'

# 22
fresh
stub ok "$linux_keys"
incoming_manifest '["fragile","net"]' '"serve /a http://a"' '"k"'
drive "$stale" apply
[ "$rc" = 0 ] || fail "22: apply with an owner turned off must succeed (rc $rc)"
logged '^ROUTINE: teardown-kept$' || fail '22: a teardown whose owner turns off must run'
logged '^ROUTINE: teardown-renamed$' || fail '22: every teardown of an owner turned off must run'
! logged '^ROUTINE: teardown-served$' || fail '22: a teardown of an owner still on must not run'

# 23
fresh
stub ok "$linux_keys"
incoming_manifest '["kept","fragile","net"]' '"serve /b http://a"' '"k"'
drive "$stale" apply
[ "$rc" = 0 ] || fail "23: apply with a moved key must succeed (rc $rc)"
logged '^ROUTINE: teardown-served$' || fail '23: a keyed teardown whose key moved must run'
[ "$(line '^ROUTINE: teardown-served$')" -lt "$(line '^activate-ran$')" ] ||
	fail '23: the keyed teardown must run before the activation'
! logged '^ROUTINE: teardown-kept$' || fail '23: an unkeyed teardown of an owner still on must not run'

# 24
fresh
stub ok "$linux_keys"
rm "$work/incoming/manifest.json"
drive "$stale" apply
[ "$rc" = 0 ] || fail "24: apply into a generation without a manifest must succeed (rc $rc)"
! logged '^ROUTINE: teardown' || fail '24: no teardown may run without the incoming manifest'
grep -q 'routine gone (teardown) skipped — a generation carries no routine manifest' "$work/out" ||
	fail '24: the skipped teardowns must report'
logged '^activate-ran$' || fail '24: the switch must proceed'

# A
fresh
stub ok "$linux_keys"
hold_lock
drive "$stale" apply
[ "$rc" = 75 ] || fail "A: an apply against a held lock must refuse with rc 75 (rc $rc)"
grep -q "another switch holds $lockfile (GATE-HOLDER 1 apply home)" "$work/err" ||
	fail 'A: the refusal must name the lock and its owner line'
grep -q 'wait for it, then re-run' "$work/err" || fail 'A: the refusal must name the way out'
! logged '^NIX: build' || fail 'A: a refused apply must build nothing'
! logged '^ROUTINE: teardown' || fail 'A: a refused apply must run no teardown'
! logged '^activate-ran$' || fail 'A: a refused apply must activate nothing'
[ ! -e "$state/switch.log" ] || fail 'A: a refused apply must receipt nothing'
no_run_files 'A: a refused apply must write no per-run driver file'
release_lock

# B
fresh
stub ok "$linux_keys"
hold_lock
drive "$stale" apply --system
[ "$rc" = 75 ] || fail "B: a system apply against a held lock must refuse with rc 75 (rc $rc)"
grep -q "another switch holds $lockfile (GATE-HOLDER 1 apply home)" "$work/err" ||
	fail 'B: the refusal must name the lock and its owner line'
! grep -q 'system switch detached' "$work/out" || fail 'B: the refusal must land before the detach'
! logged '^REBUILD: ' || fail 'B: a refused system apply must launch no runner'
! logged '^NIX: build' || fail 'B: a refused system apply must build nothing'
[ ! -e "$state/switch.log" ] || fail 'B: a refused system apply must receipt nothing'
no_run_files 'B: a refused system apply must write no per-run driver file'
release_lock

# C
fresh
stub ok "$linux_keys"
: >"$work/slow"
printf '#!/bin/sh\necho activate-ran >>"%s"\n: >"%s"\nwhile [ -e "%s" ]; do sleep 0.05; done\n' \
	"$work/log" "$work/activating" "$work/slow" >"$work/gen/activate"
chmod +x "$work/gen/activate"
drive_bg "$stale" apply
await "$work/activating" 'C: the home apply never reached the activation'
drive "$stale" apply --system
[ "$rc" = 75 ] || fail "C: a system apply under a home switch's lock must refuse with rc 75 (rc $rc)"
! logged '^REBUILD: ' || fail 'C: the refused system apply must not rebuild'
rm -f "$work/slow"
wait "$parent" || fail 'C: the home switch holding the lock must succeed'

# D
fresh
stub ok "$linux_keys"
slow_rebuild SLOW-REBUILD "$work/slow"
drive_bg "$stale" apply --system
await "$work/rebuilding" 'D: the detached runner never reached the rebuild'
first=$(run_logs)
[ -n "$first" ] || fail 'D: the detached run must carry its own log'
kill "$parent" 2>/dev/null || true
wait "$parent" 2>/dev/null || true
drive "$stale" apply --system
[ "$rc" = 75 ] || fail "D: a switch while the orphaned runner works must refuse with rc 75 (rc $rc)"
[ "$(run_logs)" = "$first" ] || fail 'D: the refused switch must write no per-run driver file of its own'
rm -f "$work/slow"
lock_free 'D: the orphaned runner never released the lock'
[ "$(cat "${first%.log}.rc" 2>/dev/null)" = 0 ] || fail "D: the orphaned run must record its own exit code"
grep -q SLOW-REBUILD "$first" || fail "D: the orphaned run's log must carry its own output"
printf '#!/bin/sh\necho "REBUILD: $*" >>"%s"\necho FAST-REBUILD\n' "$work/log" >"$work/bin/nixos-rebuild"
chmod +x "$work/bin/nixos-rebuild"
drive "$stale" apply --system
[ "$rc" = 0 ] || fail "D: a switch after the orphaned runner ends must succeed (rc $rc)"
! grep -q FAST-REBUILD "$first" || fail "D: the orphaned run's log must carry no later run's output"
grep -q FAST-REBUILD "$work/out" || fail "D: the later run must relay its own output"
! grep -q SLOW-REBUILD "$work/out" || fail "D: the later run must relay no earlier run's output"

# E
fresh
stub ok "$linux_keys"
mkdir -p "$state"
printf 'SHARED-LEFTOVER\n' >"$state/switch-driver.log"
printf '9\n' >"$state/switch-driver.rc"
printf '#!/bin/sh\necho "REBUILD: $*" >>"%s"\necho RUN-ONE\n' "$work/log" >"$work/bin/nixos-rebuild"
chmod +x "$work/bin/nixos-rebuild"
drive "$stale" apply --system
[ "$rc" = 0 ] || fail "E: the first system apply must succeed (rc $rc)"
one=$(run_logs)
[ "$(printf '%s\n' "$one" | wc -l)" = 1 ] || fail 'E: the first apply must leave one run log'
[ -e "${one%.log}.rc" ] || fail 'E: the first apply must leave its own rc beside its log'
grep -q RUN-ONE "$work/out" || fail 'E: the first parent must relay its own run'
! grep -q SHARED-LEFTOVER "$work/out" || fail 'E: a parent must relay no file but its own run log'
printf '#!/bin/sh\necho "REBUILD: $*" >>"%s"\necho RUN-TWO\n' "$work/log" >"$work/bin/nixos-rebuild"
chmod +x "$work/bin/nixos-rebuild"
drive "$stale" apply --system
[ "$rc" = 0 ] || fail "E: the second system apply must succeed (rc $rc)"
two=$(run_logs | grep -v "^$one$")
[ -n "$two" ] || fail 'E: the second apply must take a run log of its own'
[ -e "${two%.log}.rc" ] || fail 'E: the second apply must leave its own rc beside its log'
grep -q RUN-TWO "$work/out" || fail 'E: the second parent must relay its own run'
! grep -q RUN-ONE "$work/out" || fail 'E: the second parent must relay no earlier run'
! grep -q RUN-TWO "$one" || fail "E: a run's log must carry its run alone"
[ ! -e "$state/switch-driver.log" ] || fail 'E: no shared driver log may survive a run'
[ ! -e "$state/switch-driver.rc" ] || fail 'E: no shared driver rc may survive a run'

# F — the system plane: the lock crosses the re-exec and then the runner
fresh
with_origin
stub ok "$linux_keys"
drive "$stale" update --system
[ "$rc" = 0 ] || fail "F: a system update must complete its re-exec'd apply (rc $rc)"
! grep -q 'another switch holds' "$work/out" "$work/err" ||
	fail 'F: update must not refuse its own re-exec or its runner'
[ "$(g rev-parse HEAD)" = "$ahead" ] || fail 'F: update must fast-forward the checkout to origin'
logged '^REBUILD: switch' || fail "F: the re-exec'd apply must reach the rebuild"
grep -q 'generation 7 applied' "$state/switch.log" || fail "F: the re-exec'd apply must receipt"

# G
fresh
stub ok "$linux_keys"
hold_lock
kill -9 "$holder" 2>/dev/null || true
wait "$holder" 2>/dev/null || true
rm -f "$work/release"
lock_free 'G: a holder killed with SIGKILL must leave the lock free'
drive "$stale" apply
[ "$rc" = 0 ] || fail "G: a switch after a killed holder must succeed (rc $rc)"
logged '^activate-ran$' || fail 'G: the switch after a killed holder must activate'

printf 'switch-driver.sh: OK (plane guards, the flake keys, the baked keys, update over origin, failed build, the system runner, the routines, one switch at a time)\n'
