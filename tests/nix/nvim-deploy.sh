#!/bin/sh
# The nvim deploy gate: the editor domain's own activation text over a
# scratch home, under the shell options home-manager gives an activation
# (`set -eu`, `set -o pipefail`).
#
# | Case | Contract |
# | --- | --- |
# | 1 | the operator's own file and directory keep their exact modes |
# | 2 | every managed path lands, byte for byte, user-writable |
# | 3 | a second deploy over the tree succeeds and leaves case 1's modes |
# | 4 | a list entry the source dropped is pruned with its emptied parents |
# | 5 | a plugin-written lazy-lock.json keeps its content and its mode |
#
# usage: nvim-deploy.sh <activation text>
set -eu

activation=$1

work=$(mktemp -d "${TMPDIR:-/tmp}/nvim-deploy.XXXXXX")
trap 'rm -rf "$work"' EXIT

fail() {
	printf 'nvim-deploy.sh: FAIL: %s\n' "$*" >&2
	exit 1
}

HOME="$work/home"
export HOME
tree="$HOME/.config/nvim"
list="$HOME/.local/state/workstation/nvim-managed.list"

# the activation names the store tree it copies: the gate reads the
# managed payload from that same path
src=$(sed -n 's/^src="\(.*\)"$/\1/p' "$activation")
[ -n "$src" ] || fail "the activation names no source tree"
[ -d "$src" ] || fail "the activation's source tree ($src) is no directory"

run=0
deploy() {
	run=$((run + 1))
	bash -eu -o pipefail "$activation" >"$work/deploy.$run.log" 2>&1 || {
		cat "$work/deploy.$run.log" >&2
		fail "deploy $run exited nonzero"
	}
}

mode() { stat -c '%a' "$1"; }
# the user write bit of `stat -c %A` (-rw-r--r--, drwxr-xr-x)
writable() { [ "$(stat -c '%A' "$1" | cut -c3)" = w ]; }

# the operator's own paths: a read-only file and a private directory the
# payload does not carry
mkdir -p "$tree/mine"
printf 'operator\n' >"$tree/operator.lua"
chmod 0400 "$tree/operator.lua"
chmod 0700 "$tree/mine"

# a plugin-written lockfile: runtime state beside the payload, never in it
[ ! -e "$src/lazy-lock.json" ] ||
	fail "the payload carries lazy-lock.json: case 5 assumes runtime state"
printf '{\n  "oasis.nvim": { "branch": "main", "commit": "aaaa" }\n}\n' >"$tree/lazy-lock.json"
chmod 0644 "$tree/lazy-lock.json"
cp "$tree/lazy-lock.json" "$work/lazy-lock.before"

deploy

# 1 — the operator's modes survive the copy
[ "$(mode "$tree/operator.lua")" = 400 ] ||
	fail "the operator's file must keep mode 0400 (it is $(mode "$tree/operator.lua"))"
[ "$(mode "$tree/mine")" = 700 ] ||
	fail "the operator's directory must keep mode 0700 (it is $(mode "$tree/mine"))"

# 2 — the managed list is the deployed set: present, identical, writable
[ -s "$list" ] || fail "the deploy wrote no managed list"
while IFS= read -r rel || [ -n "$rel" ]; do
	[ -n "$rel" ] || continue
	[ -f "$tree/$rel" ] || fail "the managed path $rel is absent from the tree"
	cmp -s "$src/$rel" "$tree/$rel" || fail "the managed path $rel differs from the source"
	writable "$tree/$rel" || fail "the managed path $rel is not user-writable ($(mode "$tree/$rel"))"
done <"$list"
# a directory the copy created carries the store's r-x alone unless the
# copy drops the modes: the next deploy writes through it
find "$tree" -type d >"$work/dirs"
while IFS= read -r d; do
	writable "$d" || fail "the deployed directory $d is not user-writable ($(mode "$d"))"
done <"$work/dirs"

# 3 — a second deploy over the existing tree
deploy
[ "$(mode "$tree/operator.lua")" = 400 ] ||
	fail "the second deploy changed the operator's file mode (it is $(mode "$tree/operator.lua"))"
[ "$(mode "$tree/mine")" = 700 ] ||
	fail "the second deploy changed the operator's directory mode (it is $(mode "$tree/mine"))"

# 4 — the prune: a list entry the source dropped, and its emptied parents
mkdir -p "$tree/gone/deeper"
printf 'dropped\n' >"$tree/gone/deeper/dropped.lua"
printf 'gone/deeper/dropped.lua\n' >>"$list"
deploy
[ ! -e "$tree/gone" ] ||
	fail "the prune left the dropped entry's tree ($tree/gone)"
[ -d "$tree/mine" ] || fail "the prune walked past the dropped entry's parents"
[ -d "$tree" ] || fail "the prune removed the deployed tree itself"
if grep -q '^gone/' "$list"; then
	fail "the rewritten list still carries the dropped entry"
fi

# 5 — the plugin's own lockfile
cmp -s "$work/lazy-lock.before" "$tree/lazy-lock.json" ||
	fail "the deploy rewrote the plugin-written lazy-lock.json"
[ "$(mode "$tree/lazy-lock.json")" = 644 ] ||
	fail "the deploy changed the plugin-written lazy-lock.json's mode (it is $(mode "$tree/lazy-lock.json"))"

printf 'nvim-deploy.sh: OK (the operator modes hold, the managed set lands writable, a re-deploy keeps them, the dropped entry prunes, the plugin lockfile stands)\n'
