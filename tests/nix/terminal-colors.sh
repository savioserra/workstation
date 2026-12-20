#!/bin/sh
# The terminal-colors gate: the real payload over a scratch home, its stdout
# a pseudo-terminal (the payload paints only when it owns one).
#
# | Case | Contract |
# | --- | --- |
# | 1 | inside tmux: ESC P tmux; … ESC \ around the payload, every payload ESC doubled, the un-doubled payload the fixture's bytes |
# | 2 | inside tmux: an ST-terminated OSC arrives as ESC ESC \ and un-doubles to the fixture's bytes |
# | 3 | outside tmux: the fixture's bytes, unwrapped |
# | 4 | a remote shell: nothing — the terminal belongs to the machine it was opened from |
#
# usage: terminal-colors.sh <terminal-colors program>
set -eu

program=$1

work=$(mktemp -d "${TMPDIR:-/tmp}/terminal-colors.XXXXXX")
trap 'rm -rf "$work"' EXIT

esc=$(printf '\033')
bel=$(printf '\007')

fail() {
	printf 'terminal-colors.sh: FAIL: %s\n' "$*" >&2
	exit 1
}

# the bytes, as od reads them: the comparison and the failure report
hex() {
	od -An -v -tx1 "$1" | tr -s ' \n' ' '
}

dump() {
	printf '  %s:\n' "$1" >&2
	od -c -v "$2" >&2
}

# the payload over a scratch home, its stdout a pty: `script` owns the pty,
# the typescript goes nowhere and the session's bytes land in the capture
run() {
	fixture=$1
	out=$2
	shift 2
	home="$work/home"
	rm -rf "$home"
	mkdir -p "$home/.config/workstation"
	cp "$fixture" "$home/.config/workstation/terminal-colors"
	env -u TMUX -u SSH_CONNECTION HOME="$home" "$@" \
		script -qec "$program" /dev/null >"$out"
}

same() {
	[ "$(hex "$1")" = "$(hex "$2")" ] || {
		dump 'expected' "$1"
		dump 'got' "$2"
		fail "$3"
	}
}

# the wrapper's own introducer and terminator: single ESC, both of them
printf '%sPtmux;' "$esc" >"$work/introducer"
printf '%s\134' "$esc" >"$work/terminator"

# the payload between the wrapper's two ends, un-doubled
decode() {
	wrapped=$1
	total=$(wc -c <"$wrapped")
	[ "$total" -gt 9 ] || fail "the wrapped output holds no payload ($total bytes)"
	head -c 7 "$wrapped" >"$work/got-introducer"
	same "$work/introducer" "$work/got-introducer" "the output must open with ESC P tmux;"
	tail -c 2 "$wrapped" >"$work/got-terminator"
	same "$work/terminator" "$work/got-terminator" "the output must close with ESC \\"
	tail -c +8 "$wrapped" | head -c "$((total - 9))" >"$work/payload"
	# every ESC between the ends belongs to an ESC ESC pair: strike the
	# pairs and no ESC may survive
	if sed "s/$esc$esc//g" "$work/payload" | LC_ALL=C grep -q "$esc"; then
		dump 'payload' "$work/payload"
		fail "an ESC in the payload stands alone — tmux eats it"
	fi
	printf '%s' "$(sed "s/$esc$esc/$esc/g" "$work/payload")" >"$work/decoded"
}

# 1 — the pick's own shape: OSC 11, OSC 10 and OSC 4, each BEL-terminated
printf '%s]11;#1d2021%s%s]10;#ebdbb2%s%s]4;0;#282828;1;#cc241d%s' \
	"$esc" "$bel" "$esc" "$bel" "$esc" "$bel" >"$work/bel.fixture"
run "$work/bel.fixture" "$work/bel.out" TMUX=/tmp/tmux-0/default,1,0
decode "$work/bel.out"
same "$work/bel.fixture" "$work/decoded" "the un-doubled payload must be the fixture's bytes"

# 2 — an ST-terminated OSC: its ESC \ arrives doubled too
printf '%s]11;#1d2021%s\134%s]10;#ebdbb2%s' \
	"$esc" "$esc" "$esc" "$bel" >"$work/st.fixture"
run "$work/st.fixture" "$work/st.out" TMUX=/tmp/tmux-0/default,1,0
printf '%s%s\134' "$esc" "$esc" >"$work/doubled-st"
LC_ALL=C grep -qF "$(cat "$work/doubled-st")" "$work/st.out" || {
	dump 'got' "$work/st.out"
	fail "the payload's ST must arrive as ESC ESC \\"
}
decode "$work/st.out"
same "$work/st.fixture" "$work/decoded" "the un-doubled ST payload must be the fixture's bytes"

# 3 — no pane owns the terminal: the fixture's bytes, unwrapped
run "$work/bel.fixture" "$work/plain.out"
same "$work/bel.fixture" "$work/plain.out" "outside tmux the payload must arrive unwrapped"

# 4 — a remote shell repaints nothing
run "$work/bel.fixture" "$work/remote.out" SSH_CONNECTION='203.0.113.1 1 203.0.113.2 22'
[ ! -s "$work/remote.out" ] || {
	dump 'got' "$work/remote.out"
	fail "a remote shell must repaint nothing"
}

printf 'terminal-colors.sh: OK (the wrapper ends single, every payload ESC doubled, BEL and ST un-double to the fixture, unwrapped outside tmux, silent over ssh)\n'
