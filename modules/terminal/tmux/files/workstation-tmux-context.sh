# The pane border's prompt context: starship's `tmux` profile rendered in
# this shell's directory and environment, its colors as tmux styles, kept
# as the pane's @workstation-context.
# | Step | Does |
# | --- | --- |
# | token | the newest render per pane wins; an older one drops its result |
# | render | `starship prompt --profile tmux`, plain SGR (no shell wrappers) |
# | publish | `tmux set-option -p` on this shell's pane |
#
# SGR_TO_TMUX (the converter's awk program) comes from the prelude.
[ -n "${TMUX:-}" ] && [ -n "${TMUX_PANE:-}" ] || exit 0

# the server's socket dir: private to the user
token="$(dirname "${TMUX%%,*}")/workstation-context-${TMUX_PANE#%}"
echo "$$" >"$token" || exit 0

context=$(STARSHIP_SHELL='' starship prompt --profile tmux 2>/dev/null | awk -f "$SGR_TO_TMUX")

[ "$(cat "$token" 2>/dev/null)" = "$$" ] || exit 0
tmux set-option -pq -t "$TMUX_PANE" @workstation-context "$context"
