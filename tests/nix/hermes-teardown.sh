#!/bin/sh
# The agent teardown gate: the driver's own teardown_due over the agent
# home's outgoing manifest, and the uninstall's checkout guard over a
# scratch home.
# usage: hermes-teardown.sh <driver over the agent manifest> <hermes-uninstall.sh>
#
# | # | case | holds |
# | 1 | incoming: agent on, no agent teardown keyed hermes | hermesUninstall due |
# | 2 | incoming: agent on, an agent teardown keyed hermes | not due |
# | 3 | incoming: agent off | due |
# | 4 | the checkout a linked worktree (`.git` a file) with uncommitted changes | refused, nothing deleted |
set -eu
driver=$1
uninstall=$2
work=$(mktemp -d)
fail() {
	echo "hermes-teardown: $*" >&2
	exit 1
}

# the driver's teardown_due, read from the driver itself
outgoing=$(sed -n 's/^ *outgoing=\(.*\)$/\1/p' "$driver" | head -n 1)
[ -r "$outgoing/manifest.json" ] || fail "the driver names no outgoing manifest"
sed -n '/^ *teardown_due() {$/,/^ *}$/p' "$driver" >"$work/due.sh"
grep -q 'jq -e' "$work/due.sh" || fail "the driver carries no teardown_due"
# shellcheck source=/dev/null
. "$work/due.sh"

printf '{"on":["agent"],"teardown":{}}\n' >"$work/in1.json"
teardown_due "$work/in1.json" hermesUninstall ||
	fail '1: an incoming agent without the hermes-keyed teardown must run hermesUninstall'
printf '{"on":["agent"],"teardown":{"x":{"owner":"agent","key":"hermes"}}}\n' >"$work/in2.json"
! teardown_due "$work/in2.json" hermesUninstall ||
	fail '2: an incoming agent teardown keyed hermes must keep hermesUninstall from running'
printf '{"on":[],"teardown":{}}\n' >"$work/in3.json"
teardown_due "$work/in3.json" hermesUninstall ||
	fail '3: the agent off must run hermesUninstall'

# the guard: a linked worktree checkout with uncommitted changes
export HOME="$work/home" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME/.hermes"
git -c init.defaultBranch=main init -q "$work/origin"
mkdir -p "$work/origin/hermes_cli"
echo 'x' >"$work/origin/hermes_cli/main.py"
git -C "$work/origin" add -A
git -C "$work/origin" -c user.name=t -c user.email=t@t commit -qm init
git -C "$work/origin" worktree add -q "$HOME/.hermes/hermes-agent"
checkout="$HOME/.hermes/hermes-agent"
[ -f "$checkout/.git" ] || fail "4: the fixture checkout must be a linked worktree"
echo 'dirty' >>"$checkout/hermes_cli/main.py"
cat >"$work/launcher" <<EOF
#!/bin/sh
echo launched >"$work/launched"
EOF
chmod +x "$work/launcher"
rc=0
{
	echo "launcher=$work/launcher"
	echo 'gateway_pid() { :; }'
	echo 'inside() { return 1; }'
	cat "$uninstall"
} >"$work/uninstall.sh"
sh "$work/uninstall.sh" || rc=$?
[ "$rc" = 1 ] || fail "4: a dirty linked worktree must refuse the uninstall with rc 1 (rc $rc)"
[ ! -e "$work/launched" ] || fail '4: the refused uninstall must not run the launcher'
grep -q dirty "$checkout/hermes_cli/main.py" || fail '4: the refused uninstall must delete nothing'
echo "hermes-teardown: ok"
