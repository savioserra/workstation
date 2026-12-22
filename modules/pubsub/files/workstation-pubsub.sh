#!/bin/sh
# shellcheck disable=SC2016 # the jq filters carry their own $variables
# The pubsub CLI. `publish` builds the event and writes the socket with jq and
# socat; every other verb, and publish's own help and usage errors, run the
# Node CLI.
set -u

NODE=@NODE@
MAIN=@MAIN@
JQ=@JQ@
SOCAT=@SOCAT@
ID=@ID@
DARWIN=@DARWIN@

fallback() {
	exec "$NODE" "$MAIN" "$@"
}

# publish's operands: the event type, then the payload
p_operand() {
	if [ "$p_operands" -eq 0 ]; then
		p_type=$1
		p_has_type=1
	elif [ "$p_operands" -eq 1 ]; then
		p_json=$1
		p_has_json=1
	else
		return 1
	fi
	p_operands=$((p_operands + 1))
}

parse_publish() {
	p_type=
	p_has_type=0
	p_json=
	p_has_json=0
	p_socket=
	p_has_socket=0
	p_key=
	p_has_key=0
	p_source=
	p_has_source=0
	p_operands=0
	p_after_dd=0
	while [ "$#" -gt 0 ]; do
		if [ "$p_after_dd" -eq 1 ]; then
			p_operand "$1" || return 1
			shift
			continue
		fi
		case $1 in
		--socket)
			[ "$#" -ge 2 ] || return 1
			p_socket=$2
			p_has_socket=1
			shift 2
			;;
		--socket=*)
			p_socket=${1#--socket=}
			p_has_socket=1
			shift
			;;
		--key)
			[ "$#" -ge 2 ] || return 1
			p_key=$2
			p_has_key=1
			shift 2
			;;
		--key=*)
			p_key=${1#--key=}
			p_has_key=1
			shift
			;;
		--source)
			[ "$#" -ge 2 ] || return 1
			p_source=$2
			p_has_source=1
			shift 2
			;;
		--source=*)
			p_source=${1#--source=}
			p_has_source=1
			shift
			;;
		--)
			p_after_dd=1
			shift
			;;
		-*)
			return 1
			;;
		*)
			p_operand "$1" || return 1
			shift
			;;
		esac
	done
	[ "$p_has_type" -eq 1 ]
}

publish() {
	parse_publish "$@" || fallback publish "$@"

	if [ "$p_has_source" -eq 1 ]; then
		src=$p_source
	else
		src=${WORKSTATION_PUBSUB_SOURCE-cli}
	fi

	data=null
	if [ "$p_has_json" -eq 1 ]; then
		data=$p_json
	fi

	if [ "$p_has_key" -eq 1 ]; then
		line=$("$JQ" -cn --arg type "$p_type" --arg key "$p_key" --arg src "$src" --argjson data "$data" \
			'{type:$type,key:$key,source:$src,data:$data}' 2>/dev/null) || {
			printf 'workstation-pubsub: the payload is not JSON\n' >&2
			exit 2
		}
	else
		line=$("$JQ" -cn --arg type "$p_type" --arg src "$src" --argjson data "$data" \
			'{type:$type,source:$src,data:$data}' 2>/dev/null) || {
			printf 'workstation-pubsub: the payload is not JSON\n' >&2
			exit 2
		}
	fi

	if [ "$p_has_socket" -eq 1 ]; then
		socket=$p_socket
	elif [ "${WORKSTATION_PUBSUB_SOCKET+x}" = x ]; then
		socket=$WORKSTATION_PUBSUB_SOCKET
	elif [ "$DARWIN" = 1 ]; then
		if [ "${XDG_STATE_HOME+x}" = x ]; then
			state=$XDG_STATE_HOME
		else
			home=${HOME-/}
			if [ -z "$home" ]; then
				state=.local/state
			else
				state=${home%/}/.local/state
			fi
		fi
		if [ -z "$state" ]; then
			socket=workstation/pubsub.sock
		else
			socket=${state%/}/workstation/pubsub.sock
		fi
	else
		if [ "${XDG_RUNTIME_DIR+x}" = x ]; then
			base=$XDG_RUNTIME_DIR
		else
			base=/run/user/$("$ID" -u)
		fi
		if [ -z "$base" ]; then
			socket=workstation/pubsub.sock
		else
			socket=${base%/}/workstation/pubsub.sock
		fi
	fi

	if ! err=$(printf '%s\n' "$line" | "$SOCAT" -u - "UNIX-CONNECT:$socket" 2>&1); then
		newline='
'
		err=${err##*"$newline"}
		printf 'workstation-pubsub: %s: %s\n' "$socket" "${err:-connection failed}" >&2
		exit 1
	fi
}

if [ "${1-}" = publish ] && [ "$#" -gt 0 ]; then
	shift
	publish "$@"
else
	fallback "$@"
fi
