#!/usr/bin/env bash
# tmux2k's runner with its tmux option updates batched into one command
# sequence: main.sh computes the whole bar first, then sets options and keys.
current_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmux_batch=()
tmux() {
    case "${1-}" in
    set-option | set-window-option | set | bind-key)
        if [ "${#tmux_batch[@]}" -gt 0 ]; then tmux_batch+=(';'); fi
        tmux_batch+=("$@")
        ;;
    *) command tmux "$@" ;;
    esac
}
source "$current_dir/main.sh"
if [ "${#tmux_batch[@]}" -gt 0 ]; then
    command tmux "${tmux_batch[@]}"
fi
