# The terminal's own colors, from the workstation theme pick: the OSC
# sequences a terminal understands (default background, default foreground,
# the 16 palette entries when the theme defines them).
#
# The pick's file is a theme consumer's file, linked into the pick.
set -eu

file=$HOME/.config/workstation/terminal-colors
[ -r "$file" ] || exit 0
# a terminal, not a pipe
[ -t 1 ] || exit 0
# the terminal belongs to this machine: a remote shell does not repaint it
[ -z "${SSH_CONNECTION-}" ] || exit 0
seq=$(printf '%s' "$(cat "$file")")
[ -n "$seq" ] || exit 0
if [ -n "${TMUX-}" ]; then
	# through tmux: the DCS wrapper carries the sequences past the server
	# (ESC P tmux; ESC <sequences> BEL ESC \)
	printf '\033Ptmux;\033%s\033\134' "$seq"
else
	printf '%s' "$seq"
fi
