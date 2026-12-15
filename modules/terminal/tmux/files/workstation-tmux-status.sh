# The tmux program-status bridge: what a pane's programs report (OSC 7501)
# becomes the status the outer terminal shows for the client focused on that
# pane.
# | Mode | Does |
# | --- | --- |
# | collect | one pane's output stream to that pane's records; a change refreshes |
# | sync | collectors on pipe-less panes, stale state pruned, clients emitted |
# | Record | `id\|state\|kind\|progress\|app\|title\|msg`, one per line, per pane |
set -eu

self=$0
mode=${1:-}
tmux_socket=${2:-${TMUX:-}}
tmux_socket=${tmux_socket%%,*}
pane=
notify=1
memo_label=
memo_title=
[ -n "$mode" ] || exit 1
[ -n "$tmux_socket" ] || exit 1
# | mode | third argument |
# | --- | --- |
# | collect | the pane |
# | sync | the notification choice (1 or 0) |
case $mode in
collect) pane=${3:-} ;;
sync) notify=${3:-1} ;;
esac

state_dir=${XDG_STATE_HOME:-$HOME/.local/state}/workstation/tmux-status/$(printf '%s' "$tmux_socket" | tr '/.' '__')
mkdir -p "$state_dir"

tmux_cmd() { command tmux -S "$tmux_socket" "$@"; }

# the pane border's right side: user@host, the machine's canonical name
host=${WORKSTATION_HOST:-$(uname -n | cut -d. -f1)}
host_segment="[ $(id -un)@$host]"
# between the agent's status group and the session title: the pane border's
# own line glyph
border_gap="────"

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

# the focused pane's most urgent record as one root report in $wanted, or
# none; the chosen record's fields stay in w_*
desired() {
	file=$(records_file "$1")
	wanted=none
	w_state=
	w_kind=
	w_id=
	w_app=
	w_title=
	w_msg=
	w_progress=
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
	w_id=${rest%%|*}
	rest=${rest#*|}
	w_state=${rest%%|*}
	rest=${rest#*|}
	w_kind=${rest%%|*}
	rest=${rest#*|}
	w_progress=${rest%%|*}
	rest=${rest#*|}
	w_app=${rest%%|*}
	rest=${rest#*|}
	w_title=${rest%%|*}
	w_msg=${rest#*|}
	if [ -z "$w_app" ]; then
		inherited_app "$file" "$w_id"
		w_app=$inherited
	fi
	body="state=$w_state"
	[ -z "$w_kind" ] || body="$body:kind=$w_kind"
	[ -z "$w_progress" ] || body="$body:progress=$w_progress"
	[ -z "$w_app" ] || body="$body:app=$w_app"
	[ -z "$w_title" ] || body="$body:title=$w_title"
	[ -z "$w_msg" ] || body="$body:msg=$w_msg"
	wanted=$body
}

# the pane's session, window index and window name, from the pane cache
pane_info() {
	p_session=
	p_index=
	p_window=
	[ -f "$state_dir/panes" ] || return 0
	while read -r q_id q_session q_index q_window; do
		[ "$q_id" = "$1" ] || continue
		p_session=$q_session
		p_index=$q_index
		p_window=$q_window
		return 0
	done <"$state_dir/panes"
	return 0
}

# one client's terminal: the focused pane's record, or a clear, and the tab's
# progress indicator; the client's creation time rides the token, so a new
# attachment is always emitted. A hook sync passes 1: a terminal drops working,
# blocked and idle records at a prompt mark or when the program exits, so those
# are re-sent; done and error stay the terminal's to mark seen
emit_client() {
	desired "$2"
	pane_info "$2"
	title=$w_title
	if [ -z "$title" ] && [ -n "$p_session" ]; then
		label="$p_session:$p_index"
		[ -z "$p_window" ] || label="$label $p_window"
		# one encoded label per collector run, not per emit
		if [ "$memo_label" != "$label" ]; then
			memo_label=$label
			memo_title=$(printf '%s' "$label" | cut -c1-64 | base64 | tr -d '\n')
		fi
		title=$memo_title
	fi
	if [ "$wanted" = none ]; then
		body=state=clear
	else
		body=$wanted
		[ -z "$title" ] || body="$body:title=$title"
	fi
	case $w_state in
	working)
		if [ -n "$w_progress" ]; then
			progress="1;$w_progress"
		else
			progress=3
		fi
		;;
	*) progress=0 ;;
	esac
	token="$3|$2|$body|$progress"
	sanitized=$(sanitize "$1")
	cfile=$state_dir/client-$sanitized
	last=
	if [ -f "$cfile" ]; then
		read -r last <"$cfile" || true
	fi
	if [ "$token" = "$last" ]; then
		case $w_state in
		working | blocked | idle) [ "${4:-0}" = 1 ] || return 0 ;;
		*) return 0 ;;
		esac
	fi
	printf '\033]7501;%s\033\134' "$body" >"$1" 2>/dev/null || return 0
	printf '\033]9;4;%s\033\134' "$progress" >"$1" 2>/dev/null || true
	printf '%s\n' "$token" >"$state_dir/tmp-client-$sanitized.$$" 2>/dev/null || return 0
	mv -f "$state_dir/tmp-client-$sanitized.$$" "$cfile" 2>/dev/null || true
}

# a base64 msg as one line of plain text, in $decoded
decode_msg() {
	decoded=
	if ! decoded=$(printf '%s' "$1" | base64 -d 2>/dev/null); then
		if ! decoded=$(printf '%s=' "$1" | base64 -d 2>/dev/null); then
			if ! decoded=$(printf '%s==' "$1" | base64 -d 2>/dev/null); then
				decoded=
			fi
		fi
	fi
	decoded=$(printf '%s' "$decoded" | tr -d '\000-\037\177' | tr '\n' ' ' | cut -c1-120)
}

# a record change in this pane that no focused client shows: one notification
# per transition, on the terminals of the pane's session; the sync writes the
# machine's choice into the state dir, so a collector reads it per event
notify_pane() {
	desired "$pane"
	case $w_state in
	blocked | error | done) ;;
	*)
		rm -f "$state_dir/notified-${pane#%}" 2>/dev/null || true
		return 0
		;;
	esac
	notify_flag=1
	if [ -f "$state_dir/notify" ]; then
		read -r notify_flag <"$state_dir/notify" || notify_flag=1
	fi
	[ "$notify_flag" = 1 ] || return 0
	token="$w_state|$w_kind|$w_id|$w_msg"
	nfile=$state_dir/notified-${pane#%}
	if [ -f "$nfile" ]; then
		read -r last <"$nfile" || true
		[ "$token" != "$last" ] || return 0
	fi
	pane_info "$pane"
	[ -n "$p_session" ] || return 0
	text="${w_app:-tmux}: $w_state"
	[ -z "$w_kind" ] || text="$text ($w_kind)"
	if [ -n "$w_msg" ]; then
		decode_msg "$w_msg"
		[ -z "$decoded" ] || text="$text - $decoded"
	fi
	text="$text [$p_session:$p_index]"
	while read -r c_tty c_pane c_control c_created c_flags c_session; do
		[ -n "$c_tty" ] || continue
		[ "$c_control" != 1 ] || continue
		[ "$c_session" = "$p_session" ] || continue
		[ -w "$c_tty" ] || continue
		case ",$c_flags," in
		*,focused,*)
			if [ "$c_pane" = "$pane" ]; then
				continue
			fi
			;;
		esac
		printf '\033]9;%s\033\134' "$text" >"$c_tty" 2>/dev/null || true
	done <"$state_dir/clients"
	printf '%s\n' "$token" >"$nfile.tmp.$$" 2>/dev/null || return 0
	mv -f "$nfile.tmp.$$" "$nfile" 2>/dev/null || true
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

# the pane's pipe is a collector of another generation of this bridge: a
# collect invocation for this socket and pane that is not this script's
pipe_is_stale() {
	pgrep -f "workstation-tmux-status.*collect $tmux_socket $1" >/dev/null 2>&1 || return 1
	pgrep -f "$self collect $tmux_socket $1" >/dev/null 2>&1 && return 1
	return 0
}

sync_state() {
	server_pid=$(tmux_cmd display-message -p '#{pid}' 2>/dev/null) || return 0
	# a new server reuses pane ids: its records start empty
	if [ -f "$state_dir/server" ] && [ "$(cat "$state_dir/server" 2>/dev/null || true)" != "$server_pid" ]; then
		rm -f "$state_dir"/pane-* "$state_dir"/client-* "$state_dir"/tmp-* "$state_dir"/notified-* \
			"$state_dir/clients" "$state_dir/panes" "$state_dir/notify" 2>/dev/null || true
	fi
	printf '%s' "$server_pid" >"$state_dir/server" 2>/dev/null || true
	tmux_cmd set-option -g @workstation-host "$host_segment" >/dev/null 2>&1 || true
	clients=$(tmux_cmd list-clients -F '#{client_tty} #{pane_id} #{client_control_mode} #{client_created} #{client_flags} #{session_name}' 2>/dev/null) || return 0
	pipes=$(tmux_cmd list-panes -a -F '#{pane_id} #{pane_pipe}' 2>/dev/null) || return 0
	panes=$(tmux_cmd list-panes -a -F '#{pane_id} #{session_name} #{window_index} #{window_name}' 2>/dev/null) || return 0
	printf '%s\n' "$clients" >"$state_dir/tmp-clients.$$" 2>/dev/null || true
	mv -f "$state_dir/tmp-clients.$$" "$state_dir/clients" 2>/dev/null || true
	printf '%s\n' "$panes" >"$state_dir/tmp-panes.$$" 2>/dev/null || true
	mv -f "$state_dir/tmp-panes.$$" "$state_dir/panes" 2>/dev/null || true
	printf '%s\n' "$notify" >"$state_dir/tmp-notify.$$" 2>/dev/null || true
	mv -f "$state_dir/tmp-notify.$$" "$state_dir/notify" 2>/dev/null || true
	prune_state "$pipes" "$clients"
	# a pane with no pipe gets a collector; a pane whose collector belongs to
	# another generation of this bridge gets this one; a pipe of the operator's
	# stays
	printf '%s\n' "$pipes" | while read -r pane_id pipe; do
		if [ "$pipe" = 0 ]; then
			tmux_cmd pipe-pane -O -t "$pane_id" "'$self' collect '$tmux_socket' '$pane_id'" >/dev/null 2>&1 || true
			continue
		fi
		pipe_is_stale "$pane_id" || continue
		tmux_cmd pipe-pane -t "$pane_id" >/dev/null 2>&1 || true
		tmux_cmd pipe-pane -O -t "$pane_id" "'$self' collect '$tmux_socket' '$pane_id'" >/dev/null 2>&1 || true
	done
	printf '%s\n' "$clients" | while read -r c_tty c_pane c_control c_created c_flags c_session; do
		[ -n "$c_tty" ] || continue
		[ "$c_control" != 1 ] || continue
		[ -w "$c_tty" ] || continue
		emit_client "$c_tty" "$c_pane" "$c_created" 1
	done
	printf '%s\n' "$pipes" | while read -r pane_id pipe; do
		publish_decoration "$pane_id"
	done
}

# the pane's top border while a program reports: session title, model, tool and
# the color-coded status, published as the pane's @workstation-agent option;
# the border format shows it instead of the default decoration. The title and
# model come from the pane's own terminal title (`topic · model · cwd`), the
# tool from the record's app, the status from the record's state
publish_decoration() {
	desired "$1"
	dfile=$state_dir/deco-${1#%}
	if [ "$wanted" = none ]; then
		if [ -f "$dfile" ]; then
			tmux_cmd set-option -p -u -t "$1" @workstation-agent >/dev/null 2>&1 || true
			rm -f "$dfile" 2>/dev/null || true
		fi
		return 0
	fi
	p_title=$(tmux_cmd display-message -p -t "$1" '#{pane_title}' 2>/dev/null) || return 0
	p_meta=$(tmux_cmd display-message -p -t "$1" '#{session_name} #{pane_width}' 2>/dev/null) || return 0
	p_sess=${p_meta% *}
	p_width=${p_meta##* }
	key="$w_state|$w_kind|$w_app|$p_title|$p_width"
	if [ -f "$dfile" ]; then
		read -r last <"$dfile" || true
		[ "$key" != "$last" ] || return 0
	fi
	# the terminal title the ui-tui writes: `<marker> <session name> · <model>
	# · <cwd>`, name and cwd omitted when empty, a plain brand string when no
	# model is known. The model is the segment before the cwd, or the last
	# segment when there is none.
	topic=
	model=
	rest=$p_title
	has_marker=0
	case $p_title in
	*" "*)
		first=${p_title%% *}
		case $first in
		*[!A-Za-z0-9_./~+-]*)
			rest=${p_title#* }
			has_marker=1
			;;
		esac
		;;
	esac
	case $rest in
	*" · "*)
		seg_last=${rest##*" · "}
		seg_head=${rest%*" · "*}
		case $seg_last in
		"~"* | "/"* | "."* | "…"* | */*)
			# the last segment is the cwd: the model is the one before it
			model=${seg_head##*" · "}
			case $seg_head in
			*" · "*) topic=${seg_head%%" · "*} ;;
			*) topic= ;;
			esac
			;;
		*)
			model=$seg_last
			case $seg_head in
			*" · "*) topic=${seg_head%%" · "*} ;;
			*) topic=$seg_head ;;
			esac
			;;
		esac
		;;
	*)
		# no separator: a marker plus one segment is the model alone; a bare
		# word is the host or the brand, not a session title
		case $has_marker in
		1) model=$rest ;;
		*)
			case $rest in
			*" "*) topic=$rest ;;
			esac
			;;
		esac
		;;
	esac
	if [ -z "$topic" ] || [ "$topic" = "$p_sess" ]; then
		topic=$p_sess
	fi
	# the line's own width: the bracket, the gap, the border's right side
	left=$((2 + ${#w_state} + 4))
	[ -z "$model" ] || left=$((left + 1 + ${#model}))
	room=$((p_width - left - ${#host_segment} - 9))
	if [ "${#topic}" -gt "$room" ]; then
		if [ "$room" -gt 1 ]; then
			topic=$(printf '%s' "$topic" | gawk -v n="$room" '{ print substr($0, 1, n - 1) "…" }')
		else
			topic=
		fi
	fi
	case $w_state in
	working) colour=colour214 ;;
	blocked) colour=colour39 ;;
	done) colour=colour78 ;;
	error) colour=colour203 ;;
	*) colour=colour245 ;;
	esac
	# a literal # in the text would read as a tmux style
	topic=$(printf '%s' "$topic" | sed 's/#/##/g')
	model=$(printf '%s' "$model" | sed 's/#/##/g' | tr '[:upper:]' '[:lower:]')
	line="[#[fg=$colour]$w_state#[default]"
	[ -z "$model" ] || line="$line@$model"
	line="$line]$border_gap$topic"
	tmux_cmd set-option -p -t "$1" @workstation-agent "$line" >/dev/null 2>&1 || true
	printf '%s\n' "$key" >"$dfile" 2>/dev/null || true
}

# a record change in this pane: the clients focused on it are re-emitted from
# the cached client list, with no tmux call; a missing cache runs the full sync
refresh_pane() {
	if [ ! -f "$state_dir/clients" ] || [ ! -f "$state_dir/panes" ]; then
		sync_state
		return 0
	fi
	while read -r c_tty c_pane c_control c_created c_flags c_session; do
		[ "$c_pane" = "$pane" ] || continue
		[ -n "$c_tty" ] || continue
		[ "$c_control" != 1 ] || continue
		[ -w "$c_tty" ] || continue
		emit_client "$c_tty" "$c_pane" "$c_created"
	done <"$state_dir/clients"
	notify_pane
	publish_decoration "$pane"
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
