# The tmux program-status bridge: what a pane's programs report (OSC 7501)
# becomes the status the outer terminal shows for the client focused on that
# pane.
# | Mode | Does |
# | --- | --- |
# | collect | one pane's output stream to that pane's records; a change syncs |
# | sync | collectors on pipe-less panes, stale state pruned, clients emitted |
# | Record | `id\|state\|kind\|progress\|app\|title\|msg`, one per line, per pane |
set -eu

self=$0
mode=${1:-}
tmux_socket=${2:-${TMUX:-}}
tmux_socket=${tmux_socket%%,*}
pane=${3:-}
[ -n "$mode" ] || exit 1
[ -n "$tmux_socket" ] || exit 1

state_dir=${XDG_STATE_HOME:-$HOME/.local/state}/workstation/tmux-status/$(printf '%s' "$tmux_socket" | tr '/.' '__')
mkdir -p "$state_dir"

tmux_cmd() { command tmux -S "$tmux_socket" "$@"; }

sanitize() { printf '%s' "$1" | tr '/.' '__'; }

records_file() { printf '%s/pane-%s' "$state_dir" "${1#%}"; }

# trim: $trimmed is $1 without leading and trailing spaces and tabs; the
# collector reads one report per event, so this runs in the shell itself
trim() {
	trimmed=$1
	while :; do
		case $trimmed in
		" "* | "	"*) trimmed=${trimmed#?} ;;
		*) break ;;
		esac
	done
	while :; do
		case $trimmed in
		*" " | *"	") trimmed=${trimmed%?} ;;
		*) break ;;
		esac
	done
}

# an id: up to 8 segments of up to 32 [A-Za-z0-9_.+-], 128 bytes in all
valid_id() {
	[ "${#1}" -le 128 ] || return 1
	id_rest=$1/
	levels=0
	while [ -n "$id_rest" ]; do
		segment=${id_rest%%/*}
		id_rest=${id_rest#*/}
		levels=$((levels + 1))
		[ "$levels" -le 8 ] || return 1
		[ -n "$segment" ] || return 1
		[ "${#segment}" -le 32 ] || return 1
		case $segment in
		*[!A-Za-z0-9_.+-]*) return 1 ;;
		esac
	done
	return 0
}

# one report into the pane's records; a malformed pair is skipped, a report
# over a limit or with an unknown state is dropped whole
apply_report() {
	[ "${#1}" -le 4096 ] || return 1
	r_state=
	r_id=
	r_id_seen=0
	r_kind=
	r_progress=
	r_app=
	r_title=
	r_msg=
	pair_rest=$1:
	while [ -n "$pair_rest" ]; do
		pair=${pair_rest%%:*}
		pair_rest=${pair_rest#*:}
		case $pair in
		*=*) ;;
		*) continue ;;
		esac
		key=${pair%%=*}
		value=${pair#*=}
		trim "$key"
		key=$trimmed
		trim "$value"
		value=$trimmed
		[ -n "$key" ] || continue
		[ "${#key}" -le 16 ] || return 1
		case $key in
		*[!a-z]*) continue ;;
		esac
		# an id that is not a path never falls back to the root record
		if [ "$key" = id ]; then
			r_id_seen=1
			case $value in
			*[!A-Za-z0-9_.,+/=-]*) return 1 ;;
			esac
			r_id=$value
			continue
		fi
		case $value in
		*[!A-Za-z0-9_.,+/=-]*) continue ;;
		esac
		case $key in
		state) r_state=$value ;;
		kind) r_kind=$value ;;
		progress) r_progress=$value ;;
		app) r_app=$value ;;
		title) r_title=$value ;;
		msg) r_msg=$value ;;
		esac
	done
	case $r_state in
	idle | working | done | blocked | error | clear) ;;
	*) return 1 ;;
	esac
	if [ "$r_id_seen" = 1 ]; then
		valid_id "$r_id" || return 1
	fi
	[ "${#r_app}" -le 32 ] || return 1
	[ "${#r_title}" -le 256 ] || return 1
	[ "${#r_msg}" -le 2732 ] || return 1
	case $r_state in
	blocked)
		case $r_kind in
		permission | question | auth) ;;
		*) r_kind= ;;
		esac
		;;
	*) r_kind= ;;
	esac
	case $r_state in
	working | blocked) ;;
	*) r_progress= ;;
	esac
	case $r_progress in
	'') ;;
	*[!0-9]*) r_progress= ;;
	*)
		[ "$r_progress" -le 100 ] || r_progress=
		;;
	esac
	case $r_app in
	'') ;;
	*[!A-Za-z0-9_.+-]*) r_app= ;;
	esac
	write_records "$r_id" "$r_state" "$r_kind" "$r_progress" "$r_app" "$r_title" "$r_msg"
	return 0
}

# the addressed record is replaced whole; clear removes it and everything
# beneath it, and with no id every record
write_records() {
	file=$(records_file "$pane")
	tmp=$state_dir/tmp-pane-${pane#%}.$$
	: >"$tmp"
	written=0
	lines=0
	if [ -f "$file" ]; then
		while IFS='|' read -r f_id f_state f_kind f_progress f_app f_title f_msg; do
			if [ "$2" = clear ]; then
				[ -n "$1" ] || continue
				case $f_id in
				"$1" | "$1"/*) continue ;;
				esac
			elif [ "$f_id" = "$1" ]; then
				printf '%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "$5" "$6" "$7" >>"$tmp"
				written=1
				lines=$((lines + 1))
				continue
			fi
			printf '%s|%s|%s|%s|%s|%s|%s\n' "$f_id" "$f_state" "$f_kind" "$f_progress" "$f_app" "$f_title" "$f_msg" >>"$tmp"
			lines=$((lines + 1))
		done <"$file"
	fi
	if [ "$2" != clear ] && [ "$written" -eq 0 ]; then
		printf '%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "$5" "$6" "$7" >>"$tmp"
		lines=$((lines + 1))
	fi
	# the record cap: the least recently written records make way
	if [ "$lines" -gt 256 ]; then
		tail -n 256 "$tmp" >"$tmp.cap"
		mv -f "$tmp.cap" "$file"
	else
		mv -f "$tmp" "$file"
	fi
}

# a new shell prompt: working and blocked records end with the program
drop_transient() {
	file=$(records_file "$pane")
	[ -f "$file" ] || return 1
	tmp=$state_dir/tmp-pane-${pane#%}.$$
	: >"$tmp"
	changed=1
	while IFS='|' read -r f_id f_state f_kind f_progress f_app f_title f_msg; do
		case $f_state in
		working | blocked)
			changed=0
			continue
			;;
		esac
		printf '%s|%s|%s|%s|%s|%s|%s\n' "$f_id" "$f_state" "$f_kind" "$f_progress" "$f_app" "$f_title" "$f_msg" >>"$tmp"
	done <"$file"
	if [ "$changed" -eq 0 ]; then
		mv -f "$tmp" "$file"
		return 0
	fi
	rm -f "$tmp"
	return 1
}

# the app of record $2 in the file $1, in $found_app
record_app() {
	found_app=
	while IFS='|' read -r f_id f_state f_kind f_progress f_app f_title f_msg; do
		if [ "$f_id" = "$2" ]; then
			found_app=$f_app
			return 0
		fi
	done <"$1"
	return 0
}

# a record without app takes it from its nearest ancestor that has one, in
# $inherited
inherited_app() {
	id=$2
	inherited=
	while :; do
		case $id in
		*/*) id=${id%/*} ;;
		*) id= ;;
		esac
		record_app "$1" "$id"
		if [ -n "$found_app" ]; then
			inherited=$found_app
			return 0
		fi
		[ -n "$id" ] || return 0
	done
}

# the focused pane's most urgent record as one root report in $wanted, or none
desired() {
	file=$(records_file "$1")
	wanted=none
	[ -f "$file" ] || return 0
	best=9
	best_line=
	while IFS='|' read -r f_id f_state f_kind f_progress f_app f_title f_msg; do
		case $f_state in
		blocked) rank=1 ;;
		error) rank=2 ;;
		done) rank=3 ;;
		working) rank=4 ;;
		idle) rank=5 ;;
		*) rank=9 ;;
		esac
		if [ "$rank" -lt "$best" ]; then
			best=$rank
			best_line="$f_id|$f_state|$f_kind|$f_progress|$f_app|$f_title|$f_msg"
		fi
	done <"$file"
	[ -n "$best_line" ] || return 0
	rest=$best_line
	b_id=${rest%%|*}
	rest=${rest#*|}
	b_state=${rest%%|*}
	rest=${rest#*|}
	b_kind=${rest%%|*}
	rest=${rest#*|}
	b_progress=${rest%%|*}
	rest=${rest#*|}
	b_app=${rest%%|*}
	rest=${rest#*|}
	b_title=${rest%%|*}
	b_msg=${rest#*|}
	if [ -z "$b_app" ]; then
		inherited_app "$file" "$b_id"
		b_app=$inherited
	fi
	body="state=$b_state"
	[ -z "$b_kind" ] || body="$body:kind=$b_kind"
	[ -z "$b_progress" ] || body="$body:progress=$b_progress"
	[ -z "$b_app" ] || body="$body:app=$b_app"
	[ -z "$b_title" ] || body="$body:title=$b_title"
	[ -z "$b_msg" ] || body="$body:msg=$b_msg"
	wanted=$body
}

# one client's terminal: the focused pane's record, or a clear; the client's
# creation time rides the token, so a new attachment is always emitted
emit_client() {
	desired "$2"
	token="$3|$2|$wanted"
	sanitized=$(sanitize "$1")
	cfile=$state_dir/client-$sanitized
	last=
	if [ -f "$cfile" ]; then
		read -r last <"$cfile" || true
	fi
	[ "$token" != "$last" ] || return 0
	if [ "$wanted" = none ]; then
		printf '\033]7501;state=clear\033\134' >"$1" 2>/dev/null || return 0
	else
		printf '\033]7501;%s\033\134' "$wanted" >"$1" 2>/dev/null || return 0
	fi
	printf '%s\n' "$token" >"$state_dir/tmp-client-$sanitized.$$" 2>/dev/null || return 0
	mv -f "$state_dir/tmp-client-$sanitized.$$" "$cfile" 2>/dev/null || true
}

prune_state() {
	for file in "$state_dir"/pane-*; do
		[ -f "$file" ] || continue
		id=${file##*/pane-}
		case $id in
		*[!0-9]*) continue ;;
		esac
		printf '%s\n' "$1" | cut -d' ' -f1 | grep -qx -- "%$id" || rm -f "$file"
	done
	names=$(
		printf '%s\n' "$2" | while read -r tty rest; do
			if [ -n "$tty" ]; then
				printf 'client-%s\n' "$(sanitize "$tty")"
			fi
		done
	)
	for file in "$state_dir"/client-*; do
		[ -f "$file" ] || continue
		printf '%s\n' "$names" | grep -qx -- "${file##*/}" || rm -f "$file"
	done
}

sync_state() {
	server_pid=$(tmux_cmd display-message -p '#{pid}' 2>/dev/null) || return 0
	# a new server reuses pane ids: its records start empty
	if [ -f "$state_dir/server" ] && [ "$(cat "$state_dir/server" 2>/dev/null || true)" != "$server_pid" ]; then
		rm -f "$state_dir"/pane-* "$state_dir"/client-* "$state_dir"/tmp-* "$state_dir/clients" 2>/dev/null || true
	fi
	printf '%s' "$server_pid" >"$state_dir/server" 2>/dev/null || true
	clients=$(tmux_cmd list-clients -F '#{client_tty} #{pane_id} #{client_control_mode} #{client_created}' 2>/dev/null) || return 0
	panes=$(tmux_cmd list-panes -a -F '#{pane_id} #{pane_pipe}' 2>/dev/null) || return 0
	printf '%s\n' "$clients" >"$state_dir/tmp-clients.$$" 2>/dev/null || true
	mv -f "$state_dir/tmp-clients.$$" "$state_dir/clients" 2>/dev/null || true
	prune_state "$panes" "$clients"
	printf '%s\n' "$panes" | while read -r pane_id pipe; do
		[ "$pipe" = 0 ] || continue
		tmux_cmd pipe-pane -O -t "$pane_id" "'$self' collect '$tmux_socket' '$pane_id'" >/dev/null 2>&1 || true
	done
	printf '%s\n' "$clients" | while read -r tty pane_id control created; do
		[ -n "$tty" ] || continue
		[ "$control" != 1 ] || continue
		[ -w "$tty" ] || continue
		emit_client "$tty" "$pane_id" "$created"
	done
}

# a record change in this pane: the clients focused on it are re-emitted from
# the cached client list, with no tmux call; a missing cache runs the full sync
refresh_pane() {
	if [ ! -f "$state_dir/clients" ]; then
		sync_state
		return 0
	fi
	while read -r tty pane_id control created; do
		[ "$pane_id" = "$pane" ] || continue
		[ -n "$tty" ] || continue
		[ "$control" != 1 ] || continue
		[ -w "$tty" ] || continue
		emit_client "$tty" "$pane_id" "$created"
	done <"$state_dir/clients"
}

collect() {
	[ -n "$pane" ] || exit 1
	gawk -f "$STATUS_AWK" | while read -r kind body; do
		case $kind in
		report)
			if apply_report "$body"; then
				refresh_pane
			fi
			;;
		prompt)
			if drop_transient; then
				refresh_pane
			fi
			;;
		esac
	done
}

case $mode in
collect) collect ;;
sync) sync_state ;;
*) exit 1 ;;
esac
