# The client's advertised theme drives the pick: an attached client reports
# light or dark (tmux asks it, and falls back to deriving it from the
# terminal's background colour); the pick follows when this generation has a
# theme of that appearance.
#
# | Argument | Source |
# | --- | --- |
# | (none) | the most recently active client's theme |
# | light / dark | a client that just switched to it |
set -eu

want=${1:-}
if [ -z "$want" ]; then
	# the query and the terminal's answer are asynchronous: the client may
	# not have answered yet when the hook fires
	for _ in 1 2 3 4 5 6 7 8; do
		want=$(
			tmux list-clients -F '#{client_activity} #{client_active_theme}' 2>/dev/null |
				sort -rn | head -1 | cut -d' ' -f2
		)
		[ -n "$want" ] && break
		sleep 0.25
	done
fi
[ -n "$want" ] || exit 0
exec workstation-theme adopt "$want"
