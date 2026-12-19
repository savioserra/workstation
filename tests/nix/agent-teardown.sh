#!/bin/sh
# The agent teardown gate: the driver's own teardown_due over an outgoing
# generation that still carries the agent's `hermesUninstall` teardown (owner
# `agent`, key `hermes`) and the incoming agent generation's real manifest —
# the agent stays on, so only the missing key can make the teardown due.
# usage: agent-teardown.sh <driver over the outgoing fixture> <incoming manifest>
#
# | # | case | holds |
# | 1 | the incoming agent generation | the agent on, no agent teardown keyed hermes |
# | 2 | that manifest against the outgoing teardown | hermesUninstall due |
# | 3 | the control: the same manifest carrying that teardown | not due |
set -eu
driver=$1
incoming=$2
work=$(mktemp -d)
fail() {
	echo "agent-teardown: $*" >&2
	exit 1
}

# the driver's teardown_due, read from the driver itself
outgoing=$(sed -n 's/^ *outgoing=\(.*\)$/\1/p' "$driver" | head -n 1)
[ -r "$outgoing/manifest.json" ] || fail "the driver names no outgoing manifest"
jq -e '.teardown.hermesUninstall | .owner == "agent" and .key == "hermes"' \
	"$outgoing/manifest.json" >/dev/null ||
	fail "the outgoing fixture carries no agent teardown of the key it undoes"
sed -n '/^ *teardown_due() {$/,/^ *}$/p' "$driver" >"$work/due.sh"
grep -q 'jq -e' "$work/due.sh" || fail "the driver carries no teardown_due"
# shellcheck source=/dev/null
. "$work/due.sh"

# 1: what the incoming generation declares — the owner stays on, so the
# teardown can only come due on a key that generation lacks
jq -e '(.on | index("agent")) != null' "$incoming" >/dev/null ||
	fail '1: the incoming manifest must keep the agent on — the key, not the owner, decides here'
jq -e '[.teardown[] | select(.owner == "agent" and .key == "hermes")] | length == 0' \
	"$incoming" >/dev/null ||
	fail '1: the incoming agent generation must carry no teardown of that key'

# 2: the state the incoming generation dropped: the outgoing teardown runs
teardown_due "$incoming" hermesUninstall ||
	fail '2: an incoming agent carrying no teardown of the key must run hermesUninstall'

# 3: the control — the same manifest with a teardown of that key back
jq '.teardown.kept = { "owner": "agent", "key": "hermes" }' "$incoming" >"$work/kept.json"
! teardown_due "$work/kept.json" hermesUninstall ||
	fail '3: an incoming teardown of the same owner and key must keep hermesUninstall from running'
echo "agent-teardown: ok"
