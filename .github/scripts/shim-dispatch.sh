#!/bin/sh
# The launcher's dispatch gate: the real bin/workstation against a stub
# `nix`, stub dialogs and stub drivers on a private PATH.
#
# | # | Contract |
# | --- | --- |
# | 1 | help and the bare verb print usage (exit 0); unknown verbs/options exit 2 |
# | 2 | a read evals #workstation.report.<verb> on the resolved flake and prints it unchanged |
# | 3 | resolution: --flake > $WORKSTATION_FLAKE > the enclosing checkout > the staged snapshot; none fails closed |
# | 4 | writes delegate to workstation-switch; an uncaptured machine refuses; no driver fails closed |
# | 5 | add/remove: grammar, report row, baseline refusal; hosts/local/machine.json settings edited, pruned, apply offered |
# | 6 | init/setup: placeholders filled from detection, set fields kept, the detected system reconciled, convergence byte-identical, cancel writes nothing |
# | 6d | the memory dialog: off/local/remote recorded, the exposure asked with the network on, tailnet peers offered, a non-http(s) URL refused, skipped with the agent off; OpenCode on the tailnet; Orca on the machine |
# | 8 | the write plane switches the resolved checkout only |
# | 10 | theme: delegates to workstation-theme anywhere (args unchanged); no switcher fails closed naming the fix |
# | 11 | join: every two reachable hosts paired both ways, idempotent, a stale pairing re-paired, unreachable and non-linux/macOS peers left out, named destinations only when given, no pairing code printed; no Orca fails closed naming the fix |
set -eu
progname='shim-dispatch.sh'
repo_root=$(CDPATH='' cd -P "$(dirname "$0")/../.." && pwd -P)
shim=$repo_root/bin/workstation
[ -f "$shim" ] || { echo "$progname: the shim is missing at bin/workstation" >&2; exit 1; }

WORKSTATION_JQ=$(command -v jq 2>/dev/null) ||
	WORKSTATION_JQ=$(nix --extra-experimental-features 'nix-command flakes' build --no-link --print-out-paths nixpkgs#jq.bin)/bin/jq
export WORKSTATION_JQ
jq=$WORKSTATION_JQ

root=$(CDPATH='' cd -P "$(mktemp -d "${TMPDIR:-/tmp}/shim-dispatch.XXXXXX")" && pwd -P)
trap 'rm -rf "$root"' EXIT
stub_dir=$root/stub
mkdir -p "$stub_dir"
: > "$root/stub.log"

cat >"$stub_dir/nix" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >> '$root/stub.log'
machine_dir=''
prev1=''
prev2=''
for a; do
  if [ "\$prev2" = --override-input ] && [ "\$prev1" = machine-files ]; then
    machine_dir=\${a#path:}
  fi
  prev2=\$prev1
  prev1=\$a
done
case "\$*" in
  *"workstation.keys"*)
    [ "\${STUB_KEYS_FAIL:-}" != 1 ] || { printf 'stub nix: keys eval failed\n' >&2; exit 1; }
    [ -n "\${STUB_KEYS_JSON:-}" ] || { printf 'stub nix: no keys answer\n' >&2; exit 1; }
    printf '%s\n' "\$STUB_KEYS_JSON"
    exit 0
    ;;
  *"config.system.build.toplevel"*)
    [ -n "\$machine_dir" ] || { printf 'stub nix: system build has no machine-files override\n' >&2; exit 1; }
    [ -n "\${STUB_EXPECT_MODULE:-}" ] || { printf 'stub nix: no expected system module marker\n' >&2; exit 1; }
    grep -Fq "\$STUB_EXPECT_MODULE" "\$machine_dir/nixos.nix" || {
      printf 'stub nix: system build did not receive the fixture module\n' >&2
      exit 1
    }
    printf 'system-module-consumed=%s\n' "\$STUB_EXPECT_MODULE" >> '$root/stub.log'
    [ "\${STUB_SYSTEM_BUILD_FAIL:-}" != 1 ] || exit 1
    printf '%s\n' '$root/system-toplevel'
    exit 0
    ;;
  *"nix-darwin#darwin-rebuild"*)
    [ "\${STUB_DARWIN_BUILD_FAIL:-}" != 1 ] || exit 1
    printf '%s\n' '$root/darwin-drv'
    exit 0
    ;;
  *"activationPackage"*)
    [ ! -f '$root/activation-fails' ] && [ "\${STUB_HOME_BUILD_FAIL:-}" != 1 ] || exit 1
    printf '%s\n' '$root/activation'
    exit 0
    ;;
  *"report.selectable."*)
    p=\$(printf '%s' "\$*" | sed -n 's/.*selectable."\([^"]*\)".*/\1/p')
    case "\$p" in
      foundation) printf '{"baseline":true,"default":true,"kind":"baseline"}\n' ;;
      editor | terminal | terminal/tmux | theme | fonts | secrets | agent | languages)
        printf '{"baseline":false,"default":true,"kind":"domain"}\n' ;;
      network | languages/elixir | languages/go | languages/node | languages/typescript | agent/memory)
        printf '{"baseline":false,"default":false,"kind":"member"}\n' ;;
      *)
        printf 'stub nix: attribute does not exist\n' >&2
        exit 1
        ;;
    esac
    exit 0
    ;;
  *"report.selectable"*)
    printf '%s\n' '{"foundation":{"baseline":true,"default":true,"kind":"baseline"},"editor":{"baseline":false,"default":true,"kind":"domain"},"terminal":{"baseline":false,"default":true,"kind":"domain"},"terminal/tmux":{"baseline":false,"default":true,"kind":"domain"},"theme":{"baseline":false,"default":true,"kind":"domain"},"fonts":{"baseline":false,"default":true,"kind":"domain"},"secrets":{"baseline":false,"default":true,"kind":"domain"},"agent":{"baseline":false,"default":true,"kind":"domain"},"languages":{"baseline":false,"default":true,"kind":"domain"},"network":{"baseline":false,"default":false,"kind":"member"},"languages/elixir":{"baseline":false,"default":false,"kind":"member"},"languages/go":{"baseline":false,"default":false,"kind":"member"},"languages/node":{"baseline":false,"default":false,"kind":"member"},"languages/typescript":{"baseline":false,"default":false,"kind":"member"},"agent/memory":{"baseline":false,"default":false,"kind":"member"}}'
    exit 0
    ;;
esac
printf '{"stub":true}\n'
STUB
chmod +x "$stub_dir/nix"

cat > "$stub_dir/workstation-switch" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >> '$root/stub.log'
printf 'switch-flake=%s\n' "\${WORKSTATION_SWITCH_FLAKE:-}" >> '$root/stub.log'
printf 'switch-machine=%s\n' "\${WORKSTATION_SWITCH_MACHINE:-}" >> '$root/stub.log'
STUB
chmod +x "$stub_dir/workstation-switch"

printf '#!/bin/sh\nexit 1\n' > "$stub_dir/whiptail"
chmod +x "$stub_dir/whiptail"
printf '#!/bin/sh\nexit 1\n' > "$stub_dir/tailscale"
chmod +x "$stub_dir/tailscale"

fail() { echo "$progname: FAIL: $*" >&2; exit 1; }
expect_log() {
	grep -Fq "$1" "$root/stub.log" || fail "expected stub log line '$1' (got: $(tail -1 "$root/stub.log"))"
}
# machine <dir> <json> — a fixture checkout's machine file
machine() {
	mkdir -p "$1/hosts/local" "$1/hosts/template"
	printf '%s\n' "$2" >"$1/hosts/local/machine.json"
}
captured='{"host":"testhost","user":"testuser","home":"/home/testuser","system":"x86_64-linux","settings":{}}'
template='{"host":"TEMPLATE","user":"TEMPLATE","home":"/home/TEMPLATE","settings":{}}'
# q <dir> <jq filter> — query a fixture's machine file
q() { "$jq" -r "$2" "$1/hosts/local/machine.json"; }

PATH=$stub_dir:/usr/bin:/bin
export PATH
unset WORKSTATION_FLAKE WORKSTATION_SWITCH_FLAKE WORKSTATION_CHECKOUT WORKSTATION_WORKTREE
repo_ref="git+file://$repo_root?rev=$(git -C "$repo_root" rev-parse HEAD)"
repo_ovr=''
[ ! -f "$repo_root/hosts/local/machine.json" ] || repo_ovr=" --override-input machine-files path:$repo_root/hosts/local"

# 1
out=$("$shim" help) || fail 'help must exit 0'
printf '%s' "$out" | grep -q 'workstation.report' || fail 'usage must name the read surface'
printf '%s' "$out" | grep -q 'selected' || fail 'usage must name the selection verbs'
out=$("$shim") || fail 'the bare verb must exit 0'
printf '%s' "$out" | grep -q 'workstation —' || fail 'the bare verb prints usage'
rc=0
"$shim" frobnicate >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "unknown verb must exit 2 (got $rc)"
rc=0
"$shim" --bogus >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "unknown option must exit 2 (got $rc)"

# 2
out=$("$shim" --flake "$repo_root" status) || fail 'status with an explicit flake failed'
[ "$out" = '{"stub":true}' ] || fail 'the read must print the eval stdout unchanged'
expect_log "eval --quiet --quiet --quiet --json $repo_ref#workstation.report.status$repo_ovr"

# 3
WORKSTATION_FLAKE=$repo_root "$shim" plan >/dev/null || fail 'plan via WORKSTATION_FLAKE failed'
expect_log "$repo_ref#workstation.report.plan"
(cd "$repo_root/docs" && "$shim" capabilities >/dev/null) || fail 'capabilities via the checkout walk failed'
expect_log "$repo_ref#workstation.report.capabilities"
mkdir -p "$root/home"
: >"$root/stub.log"
(cd "$root/home" && HOME=$root/home WORKSTATION_CHECKOUT=$repo_root "$shim" status >/dev/null) || fail 'status via the recorded checkout failed'
expect_log "$repo_ref#workstation.report.status"
(cd "$root" && HOME=$root/bare "$shim" status 2>"$root/err") && fail 'a bare host read must fail closed'
grep -q 'no checkout to read' "$root/err" || fail 'the bare-host failure must name the fix'
(cd "$repo_root" && "$shim" capabilities languages/go >/dev/null) || fail 'a scoped read failed'
expect_log "$repo_ref#workstation.report.capabilities.\"languages/go\""
"$shim" capabilities 'bad;name' >/dev/null 2>&1 && fail 'a scope element must be a plain attribute name'

# 4
tpl=$root/templateflake
machine "$tpl" "$template"
rc=0
WORKSTATION_FLAKE=$tpl "$shim" apply 2>"$root/err" || rc=$?
[ "$rc" = 2 ] || fail 'apply must refuse the uncaptured machine with exit 2'
grep -q 'workstation init' "$root/err" || fail 'the refusal must name workstation init'
fixture=$root/fakeflake
machine "$fixture" "$captured"
WORKSTATION_FLAKE=$fixture "$shim" apply >/dev/null 2>&1 || fail 'apply must delegate to the staged driver'
expect_log 'apply'
WORKSTATION_FLAKE=$fixture "$shim" rollback --system >/dev/null 2>&1 || fail 'rollback --system must delegate'
expect_log 'rollback --system'
mv "$stub_dir/workstation-switch" "$stub_dir/workstation-switch.bak"
rc=0
WORKSTATION_FLAKE=$fixture "$shim" apply 2>"$root/err" || rc=$?
[ "$rc" = 2 ] || fail 'apply without a driver must fail closed'
grep -q 'workstation-switch' "$root/err" || fail 'the missing-driver failure must name the driver'
mv "$stub_dir/workstation-switch.bak" "$stub_dir/workstation-switch"

# 5
sf=$root/selflake
machine "$sf" "$captured"
sel() { WORKSTATION_FLAKE=$sf "$shim" "$@"; }
out=$(sel add languages/go) || fail 'add must succeed'
[ "$(q "$sf" .settings.workstation.languages.go.enable)" = true ] || fail 'add must set the enable'
printf '%s' "$out" | grep -q 'next: workstation apply' || fail 'the offer must name the next step'
before=$(cat "$sf/hosts/local/machine.json")
out=$(sel add languages/go) || fail 'a repeated add must succeed'
printf '%s' "$out" | grep -q 'already selected' || fail 'a repeated add must say so'
[ "$before" = "$(cat "$sf/hosts/local/machine.json")" ] || fail 'a repeated add must not touch the file'
out=$(sel remove languages/node) || fail 'remove of an unselected default-off path must succeed'
printf '%s' "$out" | grep -q 'already off' || fail 'the no-op remove must say so'
[ "$before" = "$(cat "$sf/hosts/local/machine.json")" ] || fail 'the no-op remove must not touch the file'
sel add languages/node languages/go >/dev/null || fail 'a multi-path add must succeed'
[ "$(q "$sf" .settings.workstation.languages.node.enable)" = true ] || fail 'the multi-path add must set its second path'
printf '#!/bin/sh\nexit 0\n' > "$stub_dir/whiptail"
sel add languages/elixir >/dev/null 2>&1 || fail 'add must succeed'
expect_log 'apply'
[ "$(q "$sf" .settings.workstation.languages.elixir.enable)" = true ] || fail 'the yes path must still write first'
printf '#!/bin/sh\nexit 1\n' > "$stub_dir/whiptail"
out=$(WORKSTATION_NO_APPLY=1 sel add languages/typescript) || fail 'the NO_APPLY add must succeed'
printf '%s' "$out" | grep -q 'WORKSTATION_NO_APPLY' || fail 'the NO_APPLY add must say the apply was skipped'
sel remove editor >/dev/null || fail 'remove editor must succeed'
[ "$(q "$sf" .settings.workstation.editor.enable)" = false ] || fail 'removing a default-on path must pin it off'
sel add editor >/dev/null || fail 're-add editor must succeed'
[ "$(q "$sf" .settings.workstation.editor.enable)" = true ] || fail 'the re-add must turn the pin on'
sel remove languages/go >/dev/null || fail 'remove of a selected language must succeed'
[ "$(q "$sf" '.settings.workstation.languages.go // "gone"')" = gone ] || fail 'removing a default-off member must drop its key'
sel remove languages >/dev/null || fail 'remove of the languages domain must succeed'
sel add languages/go >/dev/null || fail 'a member add under a disabled domain must succeed'
[ "$(q "$sf" .settings.workstation.languages.enable)" = true ] || fail 'a member add must turn its disabled domain on'
before=$(cat "$sf/hosts/local/machine.json")
out=$(sel add foundation 2>&1) && fail 'add foundation must refuse'
printf '%s' "$out" | grep -q 'baseline — always on' || fail 'the baseline refusal must say so'
for bad in foundation 'bad;path' a/b/c /leading nonsense; do
	rc=0
	sel add "$bad" >/dev/null 2>&1 || rc=$?
	[ "$rc" = 2 ] || fail "add '$bad' must exit 2 (got $rc)"
done
[ "$before" = "$(cat "$sf/hosts/local/machine.json")" ] || fail 'the refusals must not touch the file'
# a refused path in a list leaves the file untouched: every path is
# validated before any edit
rc=0
sel add languages/go 'bad;path' >"$root/err" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "an invalid path in a list must exit 2 (got $rc)"
[ "$before" = "$(cat "$sf/hosts/local/machine.json")" ] || fail 'a refused path must leave the machine file untouched'
rc=0
sel add languages/go nope >"$root/err" 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "an unknown path in a list must exit 2 (got $rc)"
[ "$before" = "$(cat "$sf/hosts/local/machine.json")" ] || fail 'an unknown path must leave the machine file untouched'
nofile=$root/nofileflake
mkdir -p "$nofile/hosts"
rc=0
WORKSTATION_FLAKE=$nofile "$shim" add editor 2>"$root/err" || rc=$?
[ "$rc" = 2 ] || fail "a missing machine file must fail closed (got $rc)"
grep -q 'workstation init' "$root/err" || fail 'the missing-file failure must name workstation init'
sel selected >/dev/null || fail 'selected must eval the report'
expect_log '#workstation.report.selections'
rc=0
sel selected extra >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail "selected must reject arguments (got $rc)"

# 6
cat >"$stub_dir/whiptail" <<'STUB'
#!/bin/sh
kind=''
def=''
prev=''
for a; do
	case $prev in --default-item) def=$a ;; esac
	case $a in --menu) kind=$a ;; esac
	prev=$a
done
case $kind in --menu) printf '%s\n' "$def" >&2; exit 0 ;; esac
printf '%s\n' "$a" >&2
STUB
init=$root/initflake
machine "$init" '{"host":"TEMPLATE","user":"TEMPLATE","home":"/home/TEMPLATE","settings":{"workstation":{"foundation":{"shell":{"extras":"stty -ixon"}}}}}'
out=$(WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$init "$shim" init) || fail 'init on the template must succeed'
printf '%s' "$out" | grep -q 'machine captured' || fail 'the capture must say it captured'
grep -q TEMPLATE "$init/hosts/local/machine.json" && fail 'init must fill every placeholder'
[ "$(q "$init" .host)" = "$(uname -n | cut -d. -f1)" ] || fail 'init must capture the host'
[ "$(q "$init" .home)" = "$HOME" ] || fail 'init must capture the home'
q "$init" .system | grep -Eq '^(x86_64|aarch64)-(linux|darwin)$' || fail 'init must capture the system'
[ "$(q "$init" .settings.workstation.foundation.shell.extras)" = 'stty -ixon' ] || fail 'init must keep the settings'
cp "$init/hosts/local/machine.json" "$root/init-before"
out=$(WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$init "$shim" init) || fail 'a converged re-init must succeed'
printf '%s' "$out" | grep -q 'already captured' || fail 'the converged re-init must say so'
cmp -s "$root/init-before" "$init/hosts/local/machine.json" || fail 'a converged re-init must not touch the file'
machine "$init" '{"host":"myhost","user":"TEMPLATE","home":"/home/TEMPLATE","system":"aarch64-linux","settings":{}}'
WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$init "$shim" init >/dev/null || fail 'init on a half-captured machine must succeed'
[ "$(q "$init" .host)" = myhost ] || fail 'init must keep the operator host'
[ "$(q "$init" .user)" != TEMPLATE ] || fail 'init must fill the placeholder user'

cat >"$stub_dir/whiptail" <<'STUB'
#!/bin/sh
kind=''
def=''
prev=''
for a; do
	case $prev in --default-item) def=$a ;; esac
	case $a in --yesno|--menu|--msgbox|--inputbox|--checklist) kind=$a ;; esac
	prev=$a
done
case $kind in
--msgbox) exit 0 ;;
--yesno) exit 1 ;;
--checklist) printf '\n' >&2; exit 0 ;;
--menu) printf '%s\n' "$def" >&2; exit 0 ;;
--inputbox) printf '%s\n' "$a" >&2; exit 0 ;;
esac
exit 1
STUB
cat >"$stub_dir/uname" <<'STUB'
#!/bin/sh
case $1 in
-s) printf '%s\n' "$STUB_UNAME_S" ;;
-m) printf '%s\n' "$STUB_UNAME_M" ;;
*) exec /usr/bin/uname "$@" ;;
esac
STUB
chmod +x "$stub_dir/uname"
for platform in 'Darwin arm64 aarch64-darwin' 'Linux aarch64 aarch64-linux'; do
	# shellcheck disable=SC2086 # split the table row into its three fields
	set -- $platform
	kernel=$1
	machine_arch=$2
	detected_system=$3
	for verb in init setup; do
		pf=$root/platform-$kernel-$verb
		# shellcheck disable=SC2016 # the jq program references its bound variable
		fixture=$("$jq" -nc --arg checkout "$pf" '{host:"capturedhost",user:"captureduser",home:"/home/captureduser",vault:"Ops",system:"x86_64-linux",leg:"home",checkout:$checkout,settings:{workstation:{foundation:{shell:{extras:"stty -ixon"}}}}}')
		if [ "$verb" = init ]; then
			mkdir -p "$pf/hosts/template"
			printf '%s\n' "$fixture" >"$pf/hosts/template/machine.json"
		else
			machine "$pf" "$fixture"
		fi
		out=$(STUB_UNAME_S=$kernel STUB_UNAME_M=$machine_arch WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$pf "$shim" "$verb") ||
			fail "$verb must reconcile the detected $detected_system system"
		[ "$(q "$pf" .system)" = "$detected_system" ] || fail "$verb must replace the stale system with $detected_system"
		[ "$(q "$pf" .host)" = capturedhost ] || fail "$verb must keep the captured host"
		[ "$(q "$pf" .user)" = captureduser ] || fail "$verb must keep the captured user"
		[ "$(q "$pf" .home)" = /home/captureduser ] || fail "$verb must keep the captured home"
		[ "$(q "$pf" .settings.workstation.foundation.shell.extras)" = 'stty -ixon' ] || fail "$verb must keep unrelated settings"
		if [ "$verb" = init ]; then
			printf '%s' "$out" | grep -q 'machine captured' || fail 'a system-only init correction must report the capture'
		fi
		cp "$pf/hosts/local/machine.json" "$root/platform-before"
		out=$(STUB_UNAME_S=$kernel STUB_UNAME_M=$machine_arch WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$pf "$shim" "$verb") ||
			fail "$verb with a matching $detected_system system must succeed"
		[ "$(q "$pf" .system)" = "$detected_system" ] || fail "$verb must keep a matching system"
		cmp -s "$root/platform-before" "$pf/hosts/local/machine.json" || fail "$verb with a matching system must converge byte-identically"
		if [ "$verb" = init ]; then
			printf '%s' "$out" | grep -q 'already captured' || fail 'a matching-system re-init must be a no-op'
		fi
	done
done
rm -f "$stub_dir/uname"
machine "$init" "$template"
cp "$init/hosts/local/machine.json" "$root/init-before"
printf '#!/bin/sh\nexit 1\n' >"$stub_dir/whiptail"
rc=0
WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$init "$shim" init >/dev/null 2>"$root/err" || rc=$?
[ "$rc" = 1 ] || fail "a cancelled capture must exit 1 (got $rc)"
grep -q 'cancelled' "$root/err" || fail 'the cancelled capture must say so'
cmp -s "$root/init-before" "$init/hosts/local/machine.json" || fail 'a cancelled capture must not touch the file'
rm "$init/hosts/local/machine.json"
mkdir -p "$init/hosts/template"
printf '%s\n' "$template" >"$init/hosts/template/machine.json"
cat >"$stub_dir/whiptail" <<'STUB'
#!/bin/sh
kind=''
def=''
prev=''
for a; do
	case $prev in --default-item) def=$a ;; esac
	case $a in --menu) kind=$a ;; esac
	prev=$a
done
case $kind in --menu) printf '%s\n' "$def" >&2; exit 0 ;; esac
printf '%s\n' "$a" >&2
STUB
WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$init "$shim" init >/dev/null 2>&1 || fail 'init must seed hosts/local from the template'
grep -q TEMPLATE "$init/hosts/local/machine.json" && fail 'the seeded capture must fill every placeholder'
rm -r "$init/hosts/local" "$init/hosts/template"
printf '#!/bin/sh\nexit 1\n' >"$stub_dir/whiptail"
rc=0
WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$init "$shim" init >/dev/null 2>"$root/err" || rc=$?
[ "$rc" = 1 ] || fail "init without a template must exit 1 (got $rc)"
grep -q 'missing (unexpected tree)' "$root/err" || fail 'the missing-template refusal must name it'

# 6c — a fresh capture's first activation: canonical keys, explicit legs,
# privileged system rebuilds, and no join or applied message after a failure
mkdir -p "$root/activation" "$root/darwin-drv/bin" "$root/operator-home"
cat >"$root/activation/activate" <<STUB
#!/bin/sh
printf '%s\n' 'activation attempted' >> '$root/stub.log'
[ "\${STUB_ACTIVATE_FAIL:-}" != 1 ] || exit 1
printf '%s\n' 'activation ran' >> '$root/stub.log'
STUB
cat >"$root/darwin-drv/bin/darwin-rebuild" <<STUB
#!/bin/sh
printf 'darwin-rebuild %s\n' "\$*" >> '$root/stub.log'
printf 'darwin-nix-config=%s\n' "\${NIX_CONFIG:-}" >> '$root/stub.log'
machine_dir=''
prev1=''
prev2=''
for a; do
  if [ "\$prev2" = --override-input ] && [ "\$prev1" = machine-files ]; then machine_dir=\${a#path:}; fi
  prev2=\$prev1
  prev1=\$a
done
[ -n "\$machine_dir" ] && [ -f "\$machine_dir/machine.json" ] || exit 1
printf '%s\n' 'darwin rebuild ran' >> '$root/stub.log'
STUB
cat >"$stub_dir/whiptail" <<'STUB'
#!/bin/sh
kind=''
prompt=''
prev=''
for a; do
	case $prev in --inputbox|--yesno) prompt=$a ;; esac
	case $a in --yesno|--menu|--msgbox|--inputbox|--checklist) kind=$a ;; esac
	prev=$a
done
case $kind in
--msgbox) exit 0 ;;
--checklist) printf '\n' >&2; exit 0 ;;
--menu)
	case $* in *'How does this machine run'*) printf '%s\n' "$STUB_LEG" >&2 ;; *) printf 'off\n' >&2 ;; esac
	exit 0
	;;
--yesno) exit 0 ;;
esac
case $prompt in
*hostname*) printf '%s\n' "$STUB_CAPTURE_HOST" >&2 ;;
*operator\ user*) printf '%s\n' "$STUB_CAPTURE_USER" >&2 ;;
*home\ directory*) printf '%s\n' "$STUB_CAPTURE_HOME" >&2 ;;
*vault*) printf 'Ops\n' >&2 ;;
*) exit 1 ;;
esac
STUB
cat >"$stub_dir/uname" <<'STUB'
#!/bin/sh
case $1 in
-s) printf '%s\n' "$STUB_UNAME_S" ;;
-m) printf '%s\n' "$STUB_UNAME_M" ;;
*) exec /usr/bin/uname "$@" ;;
esac
STUB
cat >"$stub_dir/id" <<'STUB'
#!/bin/sh
case ${1:-} in
-u) printf '%s\n' "$STUB_UID" ;;
-un) printf '%s\n' "$STUB_CAPTURE_USER" ;;
*) exec /usr/bin/id "$@" ;;
esac
STUB
cat >"$stub_dir/sudo" <<STUB
#!/bin/sh
printf 'sudo' >> '$root/stub.log'
for a; do printf ' %s' "\$a" >> '$root/stub.log'; done
printf '\nsudo-path=%s\n' "\$PATH" >> '$root/stub.log'
[ "\${1:-}" = env ] || exit 90
[ "\${2:-}" = 'NIX_CONFIG=extra-experimental-features = nix-command flakes' ] || exit 91
case "\${3:-}" in /*) ;; *) exit 92 ;; esac
for a; do case \$a in PATH=*) exit 93 ;; esac; done
PATH=/usr/bin:/bin
export PATH
exec "\$@"
STUB
cat >"$stub_dir/nixos-rebuild" <<STUB
#!/bin/sh
printf 'nixos-rebuild %s\n' "\$*" >> '$root/stub.log'
printf 'rebuild-nix-config=%s\nrebuild-path=%s\n' "\${NIX_CONFIG:-}" "\$PATH" >> '$root/stub.log'
[ "\${NIX_CONFIG:-}" = 'extra-experimental-features = nix-command flakes' ] || exit 94
machine_dir=''
prev1=''
prev2=''
for a; do
  if [ "\$prev2" = --override-input ] && [ "\$prev1" = machine-files ]; then machine_dir=\${a#path:}; fi
  prev2=\$prev1
  prev1=\$a
done
[ -n "\$machine_dir" ] || exit 95
[ -n "\${STUB_EXPECT_MODULE:-}" ] || exit 96
grep -Fq "\$STUB_EXPECT_MODULE" "\$machine_dir/nixos.nix" || exit 97
printf 'system-rebuild-module-consumed=%s\n' "\$STUB_EXPECT_MODULE" >> '$root/stub.log'
printf '%s\n' 'rebuild attempted' >> '$root/stub.log'
[ "\${STUB_REBUILD_FAIL:-}" != 1 ] || exit 1
printf '%s\n' 'rebuild ran' >> '$root/stub.log'
STUB
cat >"$stub_dir/tailscale" <<'STUB'
#!/bin/sh
[ -n "${STUB_TS:-}" ] || exit 1
cat "$STUB_TS"
STUB
cat >"$stub_dir/orca" <<STUB
#!/bin/sh
printf 'orca %s\n' "\$*" >> '$root/stub.log'
case "\${1:-} \${2:-}" in
'status --json') printf '{"result":{"runtime":{"state":"ready"}}}\n' ;;
*) exit 98 ;;
esac
STUB
chmod +x "$root/activation/activate" "$root/darwin-drv/bin/darwin-rebuild" \
	"$stub_dir/whiptail" "$stub_dir/uname" "$stub_dir/id" "$stub_dir/sudo" \
	"$stub_dir/nixos-rebuild" "$stub_dir/tailscale" "$stub_dir/orca"
cat >"$root/empty-ts.json" <<'JSON'
{"Self":{"DNSName":"self.example.ts.net.","OS":"linux"},"Peer":{}}
JSON

# fresh_init <name> — a committed checkout; the capture and system module stay ignored
fresh_init() {
	fa=$root/$1
	mkdir -p "$fa/hosts/template"
	printf 'hosts/local/\n' >"$fa/.gitignore"
	printf '{ }\n' >"$fa/flake.nix"
	printf '%s\n' '{"host":"TEMPLATE","user":"TEMPLATE","home":"/home/TEMPLATE","settings":{"workstation":{"agent":{"orca":{"enable":true}}}}}' >"$fa/hosts/template/machine.json"
	if [ -n "$module_marker" ]; then
		mkdir -p "$fa/hosts/local"
		printf '{ ... }: { } # %s\n' "$module_marker" >"$fa/hosts/local/nixos.nix"
	fi
	git -C "$fa" init -q
	git -C "$fa" add -A
	git -C "$fa" -c user.name=t -c user.email=t@t commit -qm fixture
	fa_rev=$(git -C "$fa" rev-parse HEAD)
	fa_ref="git+file://$fa?rev=$fa_rev"
}

# run_init — one isolated invocation; rc, output and the stub log are evidence
run_init() {
	: >"$root/stub.log"
	rc=0
	PATH="$case_path" HOME="$root/operator-home" USER="$capture_user" \
		WORKSTATION_FLAKE="$fa" STUB_UNAME_S="$kernel" STUB_UNAME_M="$machine_arch" \
		STUB_LEG="$leg" STUB_CAPTURE_HOST="$capture_host" STUB_CAPTURE_USER="$capture_user" \
		STUB_CAPTURE_HOME="$capture_home" STUB_UID="$uid" STUB_KEYS_JSON="$keys_json" \
		STUB_KEYS_FAIL="$keys_fail" STUB_HOME_BUILD_FAIL="$home_build_fail" \
		STUB_SYSTEM_BUILD_FAIL="$system_build_fail" STUB_DARWIN_BUILD_FAIL="$darwin_build_fail" \
		STUB_ACTIVATE_FAIL="$activation_fail" STUB_REBUILD_FAIL="$rebuild_fail" \
		STUB_EXPECT_MODULE="$module_marker" STUB_TS="$root/empty-ts.json" \
		"$shim" init >"$root/init.out" 2>"$root/init.err" || rc=$?
}

# setup_failure <name> <leg> <uid> <keys-json> — defaults for a fail-closed case
setup_failure() {
	case_name=$1
	leg=$2
	uid=$3
	keys_json=$4
	kernel=Linux
	machine_arch=x86_64
	capture_host=$case_name-host
	capture_user=testuser
	capture_home=/home/testuser
	case_path=$stub_dir:/usr/bin:/bin
	module_marker=''
	[ "$leg" != nixos ] && [ "$leg" != wsl ] || module_marker=$leg-system-module
	keys_fail=0
	home_build_fail=0
	system_build_fail=0
	darwin_build_fail=0
	activation_fail=0
	rebuild_fail=0
	fresh_init "$case_name"
}

assert_no_join_or_applied() {
	grep -q '^orca ' "$root/stub.log" && fail "$case_name must not call Orca join"
	grep -q 'workstation: join' "$root/init.out" "$root/init.err" && fail "$case_name must not print join output"
	grep -q 'workstation: applied' "$root/init.out" "$root/init.err" && fail "$case_name must not print applied"
	return 0
}
assert_no_build() {
	grep -Eq 'activationPackage|config\.system\.build\.toplevel|nix-darwin#darwin-rebuild' "$root/stub.log" &&
		fail "$case_name reached a build"
	grep -Eq 'activation attempted|rebuild attempted|darwin-rebuild ' "$root/stub.log" &&
		fail "$case_name reached activation or rebuild"
	assert_no_join_or_applied
}
limited_path() {
	limited=$root/$1
	exclude=$2
	mkdir -p "$limited"
	for tool in cat cp env git grep id mkdir mktemp mv nix nixos-rebuild orca rm sed sh sudo tailscale tr uname whiptail; do
		[ "$tool" != "$exclude" ] || continue
		tool_path=$(command -v "$tool" 2>/dev/null) || fail "limited PATH needs $tool"
		ln -s "$tool_path" "$limited/$tool"
	done
}

for row in \
	'home Linux x86_64 1000 homehost homeuser' \
	'nixos Linux x86_64 1000 nixoshost nixosuser' \
	'wsl Linux x86_64 0 wslhost wsluser'; do
	# shellcheck disable=SC2086 # split the table row into its six fields
	set -- $row
	leg=$1
	kernel=$2
	machine_arch=$3
	uid=$4
	capture_host=$5
	capture_user=$6
	[ -z "${SHIM_INIT_LEG:-}" ] || [ "$SHIM_INIT_LEG" = "$leg" ] || continue
	case_name=$leg-success
	capture_home=/home/$capture_user
	case_path=$stub_dir:/usr/bin:/bin
	keys_fail=0
	home_build_fail=0
	system_build_fail=0
	darwin_build_fail=0
	activation_fail=0
	rebuild_fail=0
	module_marker=''
	if [ "$leg" = home ]; then
		# shellcheck disable=SC2016 # the jq program references its bound variable
		keys_json=$("$jq" -nc --arg home "$capture_user@$capture_host" '{home:$home,system:null}')
	else
		module_marker=$leg-system-module
		# shellcheck disable=SC2016 # the jq program references its bound variables
		keys_json=$("$jq" -nc --arg home "$capture_user@$capture_host" --arg system "$capture_host" '{home:$home,system:$system}')
	fi
	fresh_init "$case_name"
	run_init
	[ "$rc" = 0 ] || { cat "$root/init.err" >&2; fail "$leg first activation must succeed"; }
	if [ "$leg" != home ]; then
		git -C "$fa" check-ignore -q hosts/local/nixos.nix || fail "$leg system module must be ignored"
		if grep -Fq "#homeConfigurations.\"$capture_user@$capture_host\".activationPackage" "$root/stub.log"; then
			fail "$leg used the home plane: $(grep -F '#homeConfigurations.' "$root/stub.log")"
		fi
	fi
	case $leg in
	home)
		expect_log "build --no-link --print-out-paths $fa_ref#homeConfigurations.\"$capture_user@$capture_host\".activationPackage --override-input machine-files path:$fa/hosts/local"
		expect_log 'activation ran'
		grep -Eq 'config\.system\.build\.toplevel|nixos-rebuild ' "$root/stub.log" && fail 'home must not use the system plane'
		grep -q 'next: workstation apply --system' "$root/init.out" && fail 'home must not recommend a system apply'
		grep -q 'every later update is: workstation apply$' "$root/init.out" || fail 'home must recommend workstation apply'
		;;
	nixos | wsl)
		expect_log "eval --quiet --quiet --quiet --json $fa_ref#workstation.keys --override-input machine-files path:$fa/hosts/local"
		expect_log "build --no-link --print-out-paths $fa_ref#nixosConfigurations.\"$capture_host\".config.system.build.toplevel --override-input machine-files path:$fa/hosts/local"
		expect_log "system-module-consumed=$module_marker"
		expect_log "system-rebuild-module-consumed=$module_marker"
		expect_log "nixos-rebuild switch --flake $fa_ref#$capture_host --override-input machine-files path:$fa/hosts/local"
		grep -q 'activation attempted' "$root/stub.log" && fail "$leg must not run home activation"
		if [ "$uid" = 0 ]; then
			grep -q '^sudo ' "$root/stub.log" && fail 'a root system init must not invoke sudo'
			expect_log 'rebuild-nix-config=extra-experimental-features = nix-command flakes'
		else
			expect_log "sudo env NIX_CONFIG=extra-experimental-features = nix-command flakes $stub_dir/nixos-rebuild switch --flake $fa_ref#$capture_host --override-input machine-files path:$fa/hosts/local"
			expect_log 'rebuild-path=/usr/bin:/bin'
			grep -q '^sudo .*PATH=' "$root/stub.log" && fail 'sudo must not receive a propagated user PATH'
		fi
		expect_log 'rebuild ran'
		grep -q 'every later update is: workstation apply --system$' "$root/init.out" || fail "$leg must recommend a system apply"
		;;
	esac
	expect_log 'orca status --json'
	grep -q 'join: 0 paired, 0 already paired, 0 failed' "$root/init.out" || fail "$leg success must join after activation"
	grep -q 'workstation: applied' "$root/init.out" || fail "$leg must report the applied first switch"
done

if [ -z "${SHIM_INIT_LEG:-}" ]; then
	# Darwin success control for the shared privileged-rebuild helper
	case_name=darwin-success
	leg=darwin
	kernel=Darwin
	machine_arch=arm64
	uid=1000
	capture_host=darwinhost
	capture_user=darwinuser
	capture_home=/Users/darwinuser
	case_path=$stub_dir:/usr/bin:/bin
	# shellcheck disable=SC2016 # the jq program references its bound variable
	keys_json=$("$jq" -nc --arg system "$capture_user@$capture_host" '{home:null,system:$system}')
	module_marker=''
	keys_fail=0
	home_build_fail=0
	system_build_fail=0
	darwin_build_fail=0
	activation_fail=0
	rebuild_fail=0
	fresh_init "$case_name"
	run_init
	[ "$rc" = 0 ] || { cat "$root/init.err" >&2; fail 'Darwin first activation must succeed'; }
	expect_log "build --no-link --print-out-paths --inputs-from $fa nix-darwin#darwin-rebuild"
	expect_log "sudo env NIX_CONFIG=extra-experimental-features = nix-command flakes $root/darwin-drv/bin/darwin-rebuild switch --flake $fa_ref#$capture_user@$capture_host --override-input machine-files path:$fa/hosts/local"
	expect_log 'darwin-nix-config=extra-experimental-features = nix-command flakes'
	expect_log 'darwin rebuild ran'
	grep -Eq 'homeConfigurations|activation attempted|nixos-rebuild ' "$root/stub.log" && fail 'Darwin must use only its system plane'
	grep -q 'every later update is: workstation apply --system$' "$root/init.out" || fail 'Darwin must recommend a system apply'
	expect_log 'orca status --json'
	grep -q 'workstation: applied' "$root/init.out" || fail 'Darwin must report the applied first switch'

	setup_failure keys-failure nixos 1000 '{"home":"testuser@keys-failure-host","system":"keys-failure-host"}'
	keys_fail=1
	run_init
	[ "$rc" -ne 0 ] || fail 'a keys eval failure must stop init'
	grep -q 'workstation.keys' "$root/init.err" || fail 'the keys eval failure must name workstation.keys'
	assert_no_build

	setup_failure missing-home-key home 1000 '{"home":null,"system":null}'
	run_init
	[ "$rc" -ne 0 ] || fail 'a missing home key must stop init'
	grep -q 'home key' "$root/init.err" || fail 'the missing home key failure must name it'
	assert_no_build

	setup_failure missing-system-key nixos 1000 '{"home":"testuser@missing-system-key-host","system":""}'
	run_init
	[ "$rc" -ne 0 ] || fail 'a missing system key must stop init'
	grep -q 'system key' "$root/init.err" || fail 'the missing system key failure must name it'
	assert_no_build

	setup_failure invalid-leg invalid 1000 '{"home":"testuser@invalid-leg-host","system":"invalid-leg-host"}'
	run_init
	[ "$rc" -ne 0 ] || fail 'an unsupported leg must stop init'
	grep -q 'unsupported leg' "$root/init.err" || fail 'the unsupported leg failure must name it'
	expect_log '#workstation.keys'
	assert_no_build

	setup_failure missing-rebuild nixos 1000 '{"home":"testuser@missing-rebuild-host","system":"missing-rebuild-host"}'
	limited_path missing-rebuild-path nixos-rebuild
	case_path=$limited
	run_init
	[ "$rc" -ne 0 ] || fail 'a missing nixos-rebuild must stop init'
	grep -q 'nixos-rebuild' "$root/init.err" || fail 'the missing rebuild failure must name the tool'
	assert_no_build

	setup_failure missing-sudo nixos 1000 '{"home":"testuser@missing-sudo-host","system":"missing-sudo-host"}'
	limited_path missing-sudo-path sudo
	case_path=$limited
	run_init
	[ "$rc" -ne 0 ] || fail 'missing sudo must stop a non-root system init'
	grep -q 'sudo' "$root/init.err" || fail 'the missing privilege failure must name sudo'
	assert_no_build

	setup_failure home-build-failure home 1000 '{"home":"testuser@home-build-failure-host","system":null}'
	home_build_fail=1
	run_init
	[ "$rc" -ne 0 ] || fail 'a home build failure must stop init'
	grep -q 'activation attempted' "$root/stub.log" && fail 'a failed home build must not activate'
	assert_no_join_or_applied

	setup_failure system-build-failure nixos 1000 '{"home":"testuser@system-build-failure-host","system":"system-build-failure-host"}'
	system_build_fail=1
	run_init
	[ "$rc" -ne 0 ] || fail 'a system build failure must stop init'
	grep -q 'rebuild attempted' "$root/stub.log" && fail 'a failed system build must not rebuild'
	assert_no_join_or_applied

	setup_failure home-activation-failure home 1000 '{"home":"testuser@home-activation-failure-host","system":null}'
	activation_fail=1
	run_init
	[ "$rc" -ne 0 ] || fail 'a home activation failure must stop init'
	expect_log 'activation attempted'
	grep -q 'activation ran' "$root/stub.log" && fail 'a failed activation must not report success'
	assert_no_join_or_applied

	setup_failure system-rebuild-failure nixos 1000 '{"home":"testuser@system-rebuild-failure-host","system":"system-rebuild-failure-host"}'
	rebuild_fail=1
	run_init
	[ "$rc" -ne 0 ] || fail 'a system rebuild failure must stop init'
	expect_log 'rebuild attempted'
	grep -q 'rebuild ran' "$root/stub.log" && fail 'a failed rebuild must not report success'
	assert_no_join_or_applied
fi

rm -f "$stub_dir/uname" "$stub_dir/id" "$stub_dir/sudo" "$stub_dir/nixos-rebuild" "$stub_dir/orca"
printf '#!/bin/sh\nexit 1\n' >"$stub_dir/whiptail"
printf '#!/bin/sh\nexit 1\n' >"$stub_dir/tailscale"

# 6b
sp=$root/setupflake
machine "$sp" '{"host":"oldhost","user":"testuser","home":"/home/testuser","system":"x86_64-linux","settings":{"workstation":{"languages":{"go":{"enable":true}}}}}'
cat >"$stub_dir/whiptail" <<'STUB'
#!/bin/sh
kind=''
prompt=''
prev=''
for a; do
	case $prev in --inputbox|--yesno) prompt=$a ;; esac
	case $a in --yesno|--menu|--msgbox|--inputbox|--checklist) kind=$a ;; esac
	prev=$a
done
case $kind in
--msgbox) exit 0 ;;
--yesno) exit 1 ;;
--checklist) printf '"elixir" "go"\n' >&2; exit 0 ;;
--menu)
	case $* in *'How does this machine run'*) printf 'home\n' >&2 ;; *) printf 'remote\n' >&2 ;; esac
	exit 0
	;;
esac
case $prompt in
*Hindsight*) printf 'http://memory.example:8888\n' >&2 ;;
*hostname*) printf 'newhost\n' >&2 ;;
*operator\ user*) printf 'testuser\n' >&2 ;;
*home\ directory*) printf '/home/testuser\n' >&2 ;;
*vault*) printf 'Ops\n' >&2 ;;
*) exit 1 ;;
esac
STUB
chmod +x "$stub_dir/whiptail"
WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$sp "$shim" setup >/dev/null 2>&1 ||
	fail 'setup must rerun the inquiry'
[ "$(q "$sp" .host)" = newhost ] ||
	fail "setup must re-ask a captured field (got host: $(q "$sp" .host))"
[ "$(q "$sp" .vault)" = Ops ] ||
	fail "setup must re-ask the vault (got: $(q "$sp" .vault))"
[ "$(q "$sp" .settings.workstation.languages.elixir.enable)" = true ] ||
	fail 'setup must record a checked language'
[ "$(q "$sp" .settings.workstation.languages.go.enable)" = true ] ||
	fail 'setup must keep an already-checked language checked'
[ "$(q "$sp" '.settings.workstation.languages.node // "absent"')" = absent ] ||
	fail 'an unchecked default-off language stays unset'
[ "$(q "$sp" '.settings.workstation.agent.memory | tojson')" = '{"enable":true,"mode":"remote","url":"http://memory.example:8888"}' ] ||
	fail "setup must record the remote memory and its URL (got: $(q "$sp" '.settings.workstation.agent.memory | tojson'))"

# 6d — the memory dialog: off, local (+ the tailnet), remote (tailnet peers or a URL); a bad URL refused;
# skipped with the agent off; a root user gets the local server too; OpenCode on the tailnet
cat >"$stub_dir/whiptail" <<'STUB'
#!/bin/sh
kind=''
prompt=''
prev=''
for a; do
	case $prev in --inputbox|--yesno) prompt=$a ;; esac
	case $a in --yesno|--menu|--msgbox|--inputbox|--checklist) kind=$a ;; esac
	prev=$a
done
[ -z "${STUB_LOG:-}" ] || printf '%s %s\n' "$kind" "$*" >>"$STUB_LOG"
case $kind in
--msgbox) exit 0 ;;
--yesno)
	case $prompt in
	*'Serve it'*) [ "${STUB_EXPOSE:-}" = 1 ] ;;
	*'Serve OpenCode'*) [ "${STUB_OC:-}" = 1 ] ;;
	*'Orca on this machine'*) [ "${STUB_ORCA:-}" = 1 ] ;;
	*) exit 1 ;;
	esac
	exit
	;;
--checklist) printf '\n' >&2; exit 0 ;;
--menu)
	case $* in
	*'How does this machine run'*) ans=${STUB_LEG:-home} ;;
	*'on your tailnet'*) ans=${STUB_PEER:-} ;;
	*) ans=${STUB_MENU:-} ;;
	esac
	[ -n "$ans" ] || exit 1
	printf '%s\n' "$ans" >&2
	exit 0
	;;
esac
case $prompt in
*Hindsight*) printf '%s\n' "${STUB_URL:-}" >&2 ;;
*) printf '%s\n' "$a" >&2 ;;
esac
STUB
chmod +x "$stub_dir/whiptail"
cat >"$stub_dir/tailscale" <<'STUB'
#!/bin/sh
[ -n "${STUB_TS:-}" ] || exit 1
cat "$STUB_TS"
STUB
chmod +x "$stub_dir/tailscale"
cat >"$root/ts.json" <<'JSON'
{"Self":{"DNSName":"self.example.ts.net."},"Peer":{
"a":{"DNSName":"srv.example.ts.net.","OS":"linux","Online":true},
"b":{"DNSName":"phone.example.ts.net.","OS":"iOS","Online":true},
"c":{"DNSName":"gone.example.ts.net.","OS":"linux","Online":false},
"d":{"DNSName":"lap.example.ts.net.","OS":"macOS","Online":true}}}
JSON
mm=$root/memoryflake
machine "$mm" '{"host":"memhost","user":"testuser","home":"/home/testuser","system":"x86_64-linux","settings":{"workstation":{"agent":{"memory":{"enable":true,"mode":"remote","url":"http://old.example:8888"}}}}}'
mem() { q "$mm" '.settings.workstation.agent.memory // "absent" | tojson'; }
oc() { q "$mm" '.settings.workstation.agent.opencode // "absent" | tojson'; }
STUB_LEG=nixos STUB_MENU=remote STUB_URL=https://new.example WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 ||
	fail 'setup with a remote memory must succeed'
[ "$(q "$mm" .leg)" = nixos ] || fail 'setup must record the selected linux leg'
[ "$(mem)" = '{"enable":true,"mode":"remote","url":"https://new.example"}' ] || fail "setup must record the new memory URL (got: $(mem))"
rc=0
STUB_MENU=remote STUB_URL=ftp://bad.example WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>"$root/err" || rc=$?
[ "$rc" = 2 ] || fail "a memory URL without http(s) must exit 2 (got $rc)"
grep -q 'http:// or https://' "$root/err" || fail 'the URL refusal must name the accepted schemes'
[ "$(mem)" = '{"enable":true,"mode":"remote","url":"https://new.example"}' ] || fail "a refused URL must leave the memory untouched (got: $(mem))"
: >"$root/menu.log"
STUB_MENU=local STUB_EXPOSE=1 STUB_LOG=$root/menu.log WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 ||
	fail 'setup with a local memory must succeed'
[ "$(mem)" = '{"enable":true,"mode":"local"}' ] || fail "the network off must record the local memory unexposed (got: $(mem))"
grep -q -e '--yesno' "$root/menu.log" && fail 'the network off must ask neither the memory exposure nor OpenCode on the tailnet'
STUB_MENU=off WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 || fail 'setup with the memory off must succeed'
[ "$(mem)" = '"absent"' ] || fail "memory off must return the member to its default (got: $(mem))"
machine "$mm" '{"host":"memhost","user":"testuser","home":"/home/testuser","system":"x86_64-linux","settings":{"workstation":{"agent":{"enable":false},"network":{"enable":true}}}}'
: >"$root/menu.log"
STUB_LOG=$root/menu.log WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 || fail 'setup with the agent off must not ask the memory'
[ "$(mem)" = '"absent"' ] || fail "the agent off must leave the memory unset (got: $(mem))"
grep -q -e 'Agent memory' -e 'Serve OpenCode' -e 'Orca on this machine' "$root/menu.log" && fail 'the agent off must ask neither the memory, OpenCode on the tailnet nor Orca'
machine "$mm" '{"host":"memhost","user":"root","home":"/root","system":"x86_64-linux","settings":{}}'
STUB_MENU=local WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 || fail 'a local memory for a root user must succeed'
[ "$(mem)" = '{"enable":true,"mode":"local"}' ] || fail "a root user must get the local memory (got: $(mem))"
machine "$mm" '{"host":"memhost","user":"testuser","home":"/home/testuser","system":"x86_64-linux","settings":{"workstation":{"network":{"enable":true}}}}'
: >"$root/menu.log"
STUB_MENU=local STUB_EXPOSE=1 STUB_TS=$root/ts.json STUB_LOG=$root/menu.log WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 ||
	fail 'setup with an exposed local memory must succeed'
[ "$(mem)" = '{"enable":true,"mode":"local","expose":true}' ] || fail "yes must record the exposed local memory (got: $(mem))"
grep -q 'https://self.example.ts.net/hindsight' "$root/menu.log" || fail 'the exposure question must name this node'"'"'s tailnet address'
STUB_MENU=local STUB_TS=$root/ts.json WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 || fail 'setup with an unexposed local memory must succeed'
[ "$(mem)" = '{"enable":true,"mode":"local"}' ] || fail "no must record the local memory unexposed (got: $(mem))"
: >"$root/menu.log"
STUB_MENU=remote STUB_PEER=srv.example.ts.net STUB_TS=$root/ts.json STUB_LOG=$root/menu.log WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 ||
	fail 'setup with a tailnet peer must succeed'
[ "$(mem)" = '{"enable":true,"mode":"remote","url":"https://srv.example.ts.net/hindsight"}' ] || fail "a picked peer must record its /hindsight URL (got: $(mem))"
grep -q 'lap.example.ts.net https://lap.example.ts.net/hindsight' "$root/menu.log" || fail 'the peer menu must list the online macOS peer'
grep -q -e 'phone.example' -e 'gone.example' "$root/menu.log" && fail 'the peer menu must list online linux and macOS peers only'
grep -q -e '--inputbox.*Hindsight' "$root/menu.log" && fail 'a picked peer must not ask the URL'
STUB_MENU=remote STUB_PEER=other STUB_URL=https://x.example STUB_TS=$root/ts.json WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 ||
	fail 'setup with another URL must succeed'
[ "$(mem)" = '{"enable":true,"mode":"remote","url":"https://x.example"}' ] || fail "other must record the typed URL (got: $(mem))"
STUB_MENU=off STUB_OC=1 STUB_TS=$root/ts.json WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 || fail 'setup with OpenCode on the tailnet must succeed'
[ "$(oc)" = '{"expose":true}' ] || fail "yes must record OpenCode on the tailnet (got: $(oc))"
STUB_MENU=off WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 || fail 'setup with OpenCode off the tailnet must succeed'
[ "$(oc)" = '"absent"' ] || fail "no must return OpenCode to its default (got: $(oc))"
orcasel() { q "$mm" '.settings.workstation.agent.orca // "absent" | tojson'; }
STUB_MENU=off STUB_ORCA=1 STUB_TS=$root/ts.json WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 || fail 'setup with Orca must succeed'
[ "$(orcasel)" = '{"enable":true}' ] || fail "yes must record Orca on the machine (got: $(orcasel))"
STUB_MENU=off WORKSTATION_NO_APPLY=1 WORKSTATION_FLAKE=$mm "$shim" setup >/dev/null 2>&1 || fail 'setup without Orca must succeed'
[ "$(orcasel)" = '"absent"' ] || fail "no must return Orca to its default (got: $(orcasel))"
printf '#!/bin/sh\nexit 1\n' >"$stub_dir/tailscale"
printf '#!/bin/sh\nexit 1\n' >"$stub_dir/whiptail"

# 8
last_switch() { grep '^switch-flake=' "$root/stub.log" | tail -n 1; }
co=$root/checkout
machine "$co" "$captured"
mkdir -p "$co/bin" "$co/docs"
: >"$co/bin/workstation"
: >"$co/flake.nix"
co_real=$(CDPATH='' cd -P "$co" && pwd -P)
(cd "$co/docs" && "$shim" apply >/dev/null 2>&1) || fail 'apply inside a checkout must delegate'
[ "$(last_switch)" = "switch-flake=$co_real" ] || fail "apply inside a checkout must hand it over (got: $(last_switch))"
printf '#!/bin/sh\nexit 0\n' > "$stub_dir/whiptail"
WORKSTATION_FLAKE=$co "$shim" add languages/go >/dev/null 2>&1 || fail 'add in a checkout must succeed'
[ "$(last_switch)" = "switch-flake=$co_real" ] || fail "the apply offer must switch the edited checkout (got: $(last_switch))"
printf '#!/bin/sh\nexit 1\n' > "$stub_dir/whiptail"
WORKSTATION_FLAKE=$fixture "$shim" apply >/dev/null 2>&1 || fail 'apply must delegate'
[ "$(last_switch)" = "switch-flake=" ] || fail "a flake without the launcher must not reach the driver (got: $(last_switch))"
last_machine() { grep '^switch-machine=' "$root/stub.log" | tail -n 1; }
[ "$(last_machine)" = "switch-machine=" ] || fail "a flake without the launcher must not hand over machine files (got: $(last_machine))"
gco=$root/gitcheckout
machine "$gco" "$captured"
mkdir -p "$gco/bin"
: >"$gco/bin/workstation"
: >"$gco/flake.nix"
printf 'hosts/local/\n' >"$gco/.gitignore"
git -C "$gco" init -q
git -C "$gco" add -A
git -C "$gco" -c user.name=t -c user.email=t@t commit -qm fixture
gco_real=$(CDPATH='' cd -P "$gco" && pwd -P)
gco_rev=$(git -C "$gco" rev-parse HEAD)
printf 'work in progress\n' >"$gco/bin/workstation"
(cd "$gco" && "$shim" apply >/dev/null 2>&1) || fail 'apply in a git checkout must delegate'
[ "$(last_switch)" = "switch-flake=git+file://$gco_real?rev=$gco_rev" ] || fail "a git checkout must hand over its committed HEAD (got: $(last_switch))"
[ "$(last_machine)" = "switch-machine=$gco_real/hosts/local" ] || fail "a git checkout must hand over its working-tree machine files (got: $(last_machine))"
(cd "$gco" && WORKSTATION_WORKTREE=1 "$shim" apply >/dev/null 2>&1) || fail 'apply with WORKSTATION_WORKTREE must delegate'
[ "$(last_switch)" = "switch-flake=$gco_real" ] || fail "WORKSTATION_WORKTREE must hand over the working tree (got: $(last_switch))"
(cd "$co" && WORKSTATION_SWITCH_FLAKE=/operator/flake "$shim" apply >/dev/null 2>&1) || fail 'apply must delegate'
[ "$(last_switch)" = "switch-flake=/operator/flake" ] || fail "an operator-set WORKSTATION_SWITCH_FLAKE must win (got: $(last_switch))"

# 10
cat >"$stub_dir/workstation-theme" <<STUB
#!/bin/sh
printf 'workstation-theme %s\n' "\$*" >> '$root/stub.log'
STUB
chmod +x "$stub_dir/workstation-theme"
: >"$root/stub.log"
(cd "$root" && "$shim" theme light) >/dev/null 2>&1 || fail 'theme <name> must delegate outside a checkout'
expect_log 'workstation-theme light'
: >"$root/stub.log"
"$shim" theme >/dev/null 2>&1 || fail 'the bare theme verb must delegate'
grep -qx 'workstation-theme ' "$root/stub.log" || fail 'the bare theme verb must pass no arguments'
rm -f "$stub_dir/workstation-theme"
rc=0
"$shim" theme light 2>"$root/err" || rc=$?
[ "$rc" = 2 ] || fail "theme without the switcher must exit 2 (got $rc)"
grep -q 'workstation add theme' "$root/err" || fail 'the missing-switcher failure must name the fix'

# 11 — join: every two reachable hosts paired both ways over stub ssh, idempotent,
# a stale pairing paired again, an unreachable peer skipped, no code printed
js=$root/join
mkdir -p "$js"
cat >"$stub_dir/tailscale" <<'STUB'
#!/bin/sh
h=${ORCA_STUB_HOST:-a}
cat <<JSON
{
  "Self": {"ID": "n$h", "HostName": "$h", "DNSName": "$h.example.ts.net.", "OS": "linux"},
  "Peer": {
    "pb": {"DNSName": "b.example.ts.net.", "OS": "linux", "Online": true},
    "pc": {"DNSName": "c.example.ts.net.", "OS": "macOS", "Online": true},
    "pd": {"DNSName": "d.example.ts.net.", "OS": "iOS", "Online": true},
    "pe": {"DNSName": "e.example.ts.net.", "OS": "linux", "Online": false}
  }
}
JSON
STUB
cat >"$stub_dir/ssh" <<'STUB'
#!/bin/sh
while [ $# -gt 0 ]; do
	case $1 in -o) shift 2 ;; *) break ;; esac
done
h=${1#*@}
h=${h%%.*}
case " ${STUB_SSH_DOWN:-} " in *" $h "*) exit 255 ;; esac
ORCA_STUB_HOST=$h exec sh -s
STUB
cat >"$stub_dir/orca" <<'STUB'
#!/bin/sh
h=${ORCA_STUB_HOST:-a}
s=$ORCA_STUB_STATE/$h
mkdir -p "$s/env"
printf '%s %s\n' "$h" "$*" >>"$ORCA_STUB_STATE/calls"
arg() { while [ $# -gt 1 ]; do [ "$1" = "$want" ] && { printf '%s' "$2"; return; }; shift; done; }
case "$1 $2" in
'status --json') printf '{\n  "result": {\n    "runtime": {\n      "state": "ready"\n    }\n  }\n}\n' ;;
'status --environment')
	if [ "$(cat "$s/env/$3" 2>/dev/null)" = valid ]; then c=connected; else c=disconnected; fi
	printf '{"ok": true, "result": {"runtime": {"connectionState": "%s"}}}\n' "$c"
	;;
'environment list')
	printf '{"result": {"environments": ['
	sep=''
	for f in "$s"/env/*; do [ -e "$f" ] || continue; printf '%s{"name": "%s"}' "$sep" "${f##*/}"; sep=','; done
	printf ']}}\n'
	;;
'pair --json')
	n=$(($(cat "$s/count" 2>/dev/null || echo 0) + 1))
	echo "$n" >"$s/count"
	printf '{"result": {"pairingUrl": "orca://pair?co=%s-%s"}}\n' "$h" "$n"
	;;
'environment add')
	want=--name; name=$(arg "$@")
	want=--pairing-code; code=$(arg "$@")
	case $code in "orca://pair?co=$name-"*) echo valid >"$s/env/$name"; echo '{"ok": true}' ;; *) echo '{"ok": false}' ;; esac
	;;
'environment rm') rm -f "$s/env/$4"; echo '{"ok": true}' ;;
esac
STUB
chmod +x "$stub_dir/tailscale" "$stub_dir/ssh" "$stub_dir/orca"
saved() { for f in "$js/state/$1/env"/*; do [ -e "$f" ] && printf '%s ' "${f##*/}"; done; }
export ORCA_STUB_STATE="$js/state"
out=$("$shim" join 2>&1) || fail "join over reachable peers must succeed (got: $out)"
printf '%s\n' "$out" | grep -q 'join: 6 paired, 0 already paired, 0 failed' || fail "join must pair every two hosts both ways (got: $out)"
[ "$(saved a)$(saved b)$(saved c)" = 'b c a c a b ' ] || fail "each host must save the other two (got: a=$(saved a) b=$(saved b) c=$(saved c))"
[ -z "$(saved d)$(saved e)" ] || fail 'join must leave non-linux/macOS and offline peers out'
printf '%s\n' "$out" | grep -q 'orca://' && fail 'join must never print a pairing code'
out=$("$shim" join 2>&1) || fail "a converged join must succeed (got: $out)"
printf '%s\n' "$out" | grep -q 'join: 0 paired, 6 already paired, 0 failed' || fail "a converged join must pair nothing (got: $out)"
echo stale >"$js/state/b/env/c"
out=$("$shim" join 2>&1) || fail "join over a stale pairing must succeed (got: $out)"
printf '%s\n' "$out" | grep -q 'b -> c paired' || fail "a stale pairing must be paired again (got: $out)"
printf '%s\n' "$out" | grep -q 'join: 1 paired, 5 already paired' || fail "only the stale pairing must move (got: $out)"
rm -rf "$js/state"
out=$(STUB_SSH_DOWN=c "$shim" join 2>&1) || fail "join with an unreachable peer must succeed (got: $out)"
printf '%s\n' "$out" | grep -q 'c.example.ts.net skipped — unreachable' || fail "an unreachable peer must be named as skipped (got: $out)"
printf '%s\n' "$out" | grep -q 'join: 2 paired, 0 already paired, 0 failed' || fail "the reachable hosts must still pair (got: $out)"
rm -rf "$js/state"
out=$("$shim" join b.example.ts.net 2>&1) || fail "join with a named destination must succeed (got: $out)"
[ "$(saved a)$(saved b)$(saved c)" = 'b a ' ] || fail "a named destination must limit the join to it (got: a=$(saved a) b=$(saved b) c=$(saved c))"
rm -f "$stub_dir/orca"
rc=0
HOME=$js "$shim" join 2>"$root/err" || rc=$?
[ "$rc" = 2 ] || fail "join without Orca must exit 2 (got $rc)"
grep -q 'workstation add agent/orca' "$root/err" || fail 'join without Orca must name the fix'
unset ORCA_STUB_STATE
printf '#!/bin/sh\nexit 1\n' >"$stub_dir/tailscale"
rm -f "$stub_dir/ssh"

echo "$progname: OK (dispatch, resolution order, delegation, fail-closed, selection, init, switch-checkout, theme and join paths all hold)"
