# The terminal's own colors, from the workstation theme pick: the OSC
# sequences a terminal understands (default background, default foreground,
# the 16 palette entries when the theme defines them).
#
# The pick's file is a theme consumer's file, linked into the pick.
set -eu

file=$HOME/.config/workstation/terminal-colors
[ -r "$file" ] || exit 0
# the terminal belongs to this machine: a remote shell does not repaint it
[ -z "${SSH_CONNECTION-}" ] || exit 0
seq=$(printf '%s' "$(cat "$file")")
[ -n "$seq" ] || exit 0
if [ -t 1 ]; then
	# our own terminal; through tmux when a pane owns it
	# ESC P tmux; <payload, every ESC doubled> ESC \
	if [ -n "${TMUX-}" ]; then
		# the payload carries an OSC per sequence: tmux reads a doubled
		# ESC as one, so every ESC doubles, the wrapper's own stays single
		esc=$(printf '\033')
		inner=$(printf '%s' "$seq" | sed "s/$esc/$esc$esc/g")
		printf '\033Ptmux;%s\033\134' "$inner"
	else
		printf '%s' "$seq"
	fi
	exit 0
fi

# No terminal of our own — the tmux bar's switch runs the pick server-side:
# paint the clients whose session is local (an SSH session's terminal belongs
# to the machine it was opened from).
tmux list-clients -F '#{client_tty} #{session_name}' 2>/dev/null | while read -r tty session; do
	[ -w "$tty" ] || continue
	# only a session that CARRIES the variable is remote (tmux prints
	# `-NAME` for a removed one and fails for an unknown one)
	case "$(tmux show-environment -t "$session" SSH_CONNECTION 2>/dev/null)" in
	SSH_CONNECTION=*) continue ;;
	esac
	printf '%s' "$seq" >"$tty"
done
