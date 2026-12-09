# The research plugin: Hindsight-backed research with a live TUI

The agent domain ships `modules/agent/plugins/research/`: a Hermes plugin
that answers a question from fetched sources, remembers them in Hindsight and
reflects over them, watched in a full-screen tmux popup.

## The wiring

| Piece | Where |
| --- | --- |
| the plugin tree | `modules/agent/plugins/research/` — served to `~/.hermes/plugins/research` by `programs.hermes.plugins.research` |
| the session toolset | `research` — the toolsets ensure adds it to `platform_toolsets.cli` |
| the command | `/research <question> [--url <url> ...]` — `ctx.register_command` |
| the tool | `research` — `ctx.register_tool` |
| the Hindsight address, tenant, bank | `programs.hermes.research.{api,tenant,bank}` — the machine's settings render them into `~/.hermes/research.json` |
| the tenant secret | the environment (`HINDSIGHT_TENANT_SECRET`) or the secrets domain's env file (`workstation.secrets.envFile`), never the rendered file |

The plugin is unconfigured when `api` or `tenant` is null: its tool answers
with the missing names instead of failing obscurely.

## The pipeline

| Stage | Does |
| --- | --- |
| recall | asks the bank which tools the operator uses to fetch sources |
| fetch | fetches the sources with that tool (the agent's web tools) or directly |
| transform | text to documents (`document_id` per source, 40 000 chars) |
| retain | the documents into the bank (`POST /v1/default/banks/{bank}/memories`) |
| reflect | the answer over the bank (`POST /v1/default/banks/{bank}/reflect`) |

The recall names the fetch tool only once the bank HOLDS tool-usage memories;
the plugin does not write them back yet, so the tool stays the direct fetch
until that lands.

## The Hindsight API (measured against 1.3.0)

| Operation | Route | Shape |
| --- | --- | --- |
| banks | `GET /v1/default/banks` | `{"banks": [...]}` |
| retain (text) | `POST /v1/default/banks/{bank}/memories` | `{"items": [{"content", "document_id", "context", "metadata"}]}` — `document_id` rides the ITEM |
| retain (asset) | `POST /v1/default/banks/{bank}/files/retain` | multipart: `files` + a JSON `request` string |
| recall | `POST /v1/default/banks/{bank}/memories/recall` | `{"query", "types", "max_tokens"}` |
| reflect | `POST /v1/default/banks/{bank}/reflect` | `{"query", "budget", "context", "response_schema", "include_facts"}` |
| documents | `GET /v1/default/banks/{bank}/documents` | the retained documents |

| Fact | Value |
| --- | --- |
| the public docs' `/memories/retain` | 405 on this image; the route is `/memories` |
| auth | `Authorization: Bearer tk1.<tenant_id>.<generation>.<hmac>`; the key must match a live `tenancy.keys` row (the tenant's schema is `t_<tenant_id>`) |
| retain cost | 2 870 tokens for one 115-char document (the extraction runs an LLM) |
| reflect cost | 16 961 in / 806 out for one document; 48 089 in / 443 out for two (budget `low`) |
| reflect latency | 38 s for two documents |
| the tenant row | `tenancy.keys` needs `inserted_at` and `updated_at` (NOT NULL) |

## The laws

- The plugin runs in the GATEWAY: no `TMUX`, no `TMUX_PANE`, no nix-profile
  PATH. The popup's client and pane are resolved at call time; the tmux and
  python paths are baked in at build time.
- A plugin loads when the gateway starts: after an apply, the gateway needs a
  restart before a new session carries the tool (`hermes gateway restart`
  from a shell outside the gateway).
- The progress popup waits for a key before it closes; a probe that never
  sends one hangs until the timeout.
