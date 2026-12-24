#!/bin/sh
# The agent-speak CLI: voice output for agents. Synthesizes with the locked
# engine environment (engine/uv.lock) and plays through the platform player.
# | Setting | Source |
# | --- | --- |
# | the model, the voice bank | the prelude (store paths) |
# | the engine | Python and uv from `mise.lock` (a mise of its own: data under `~/.local/share/agent-speak/mise`, no global config); the venv `~/.local/share/agent-speak/venv`, synced to `uv.lock` at call |
# | playback | afplay (darwin), paplay / pw-play / aplay (linux) |
# | the debug log, the playback lock | `~/.local/share/agent-speak` |
set -eu
: "${project:?the prelude sets project}"
: "${model:?the prelude sets model}"
: "${voices:?the prelude sets voices}"

data=${XDG_DATA_HOME:-$HOME/.local/share}/agent-speak
state=${XDG_STATE_HOME:-$HOME/.local/state}/agent-speak
export MISE_DATA_DIR="$data/mise"
export MISE_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/agent-speak/mise"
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
export AGENT_SPEAK_MODEL="$model" AGENT_SPEAK_VOICES="$voices"
exec uv run --frozen --no-dev --project "$project" python "$project/speak.py" "$@"
