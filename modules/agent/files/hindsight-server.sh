#!/bin/sh
# The local Hindsight server: the operator's env file, then the server from
# the locked environment (`modules/agent/hindsight/uv.lock`). The prelude
# sets `project`, `port`, `database`, `ca_bundle`.
# | Setting | Source |
# | --- | --- |
# | the LLM (`HINDSIGHT_API_LLM_*`), any other `HINDSIGHT_API_*` | `${XDG_CONFIG_HOME:-~/.config}/hindsight/llm.env` |
# | embeddings, reranker, knowledge-bank embeddings | ONNX in process, unless the env file names others |
# | bind address, port, database | the prelude |
# | TLS roots | `SSL_CERT_FILE` when set, else the nixpkgs CA bundle |
# | the environment | Python and uv from `mise.lock` (a mise of its own: data under `${XDG_DATA_HOME:-~/.local/share}/hindsight/mise`, no global config); the venv `${XDG_DATA_HOME:-~/.local/share}/hindsight/venv`, synced to `uv.lock` at start |
# | uid 0 | a user namespace mapping it to nobody: the embedded PostgreSQL refuses root; files stay root's |
# | no env file | exit 0: the server stays down |
set -eu
: "${project:?the prelude sets project}"
: "${port:?the prelude sets port}"
: "${database:?the prelude sets database}"
: "${ca_bundle:?the prelude sets ca_bundle}"

env_file=${XDG_CONFIG_HOME:-$HOME/.config}/hindsight/llm.env
if [ ! -r "$env_file" ]; then
  echo "hindsight-server: $env_file absent — the server stays down (HINDSIGHT_API_LLM_PROVIDER, HINDSIGHT_API_LLM_API_KEY, HINDSIGHT_API_LLM_MODEL)" >&2
  exit 0
fi
set -a
# shellcheck source=/dev/null
. "$env_file"
set +a

export HINDSIGHT_API_EMBEDDINGS_PROVIDER="${HINDSIGHT_API_EMBEDDINGS_PROVIDER:-onnx}"
export HINDSIGHT_API_RERANKER_PROVIDER="${HINDSIGHT_API_RERANKER_PROVIDER:-onnx}"
export HINDSIGHT_API_KB_EMBEDDINGS_PROVIDER="${HINDSIGHT_API_KB_EMBEDDINGS_PROVIDER:-text}"
export HINDSIGHT_API_HOST=127.0.0.1
export HINDSIGHT_API_PORT="$port"
export HINDSIGHT_API_DATABASE_URL="$database"
export SSL_CERT_FILE="${SSL_CERT_FILE:-$ca_bundle}"
data=${XDG_DATA_HOME:-$HOME/.local/share}/hindsight
state=${XDG_STATE_HOME:-$HOME/.local/state}/hindsight
export MISE_DATA_DIR="$data/mise"
export MISE_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/hindsight/mise"
export MISE_STATE_DIR="$state/mise"
export MISE_CONFIG_DIR="$state/mise/config"
export MISE_GLOBAL_CONFIG_FILE="$MISE_CONFIG_DIR/config.toml"
export MISE_TRUSTED_CONFIG_PATHS="$project"
export MISE_LOCKED=1 MISE_YES=1
mise -C "$project" install --quiet
PATH="$(mise -C "$project" bin-paths | tr '\n' ':')$PATH"
export UV_PROJECT_ENVIRONMENT="$data/venv"
UV_PYTHON="$(mise -C "$project" which python)"
export UV_PYTHON UV_PYTHON_DOWNLOADS=never
set -- uv run --frozen --no-dev --project "$project" hindsight-api
[ "$(id -u)" != 0 ] || set -- unshare --user --map-user=65534 --map-group=65534 -- "$@"
exec "$@"
