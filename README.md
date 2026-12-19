# workstation

Every machine you own — a linux box, a WSL host, a mac — carrying the same
tools, switched by one command and rolled back by another.

The whole workstation is nix declarations: the shell and prompt, Neovim
(LazyVim) with per-language setups, fonts, the CLI toolset, secrets
wiring, the Hermes and OpenCode agents and their Hindsight memory.
One nixpkgs input decides every version. Nothing is installed by hand,
nothing drifts between machines.

Why:

- **One command per machine.** `workstation init` captures a machine,
  `workstation apply` switches it to what `main` builds. Updates are
  atomic with rollback; a switch that changes nothing deployed builds
  nothing new.
- **Per-machine choices, one tree.** Turn a capability on or off without
  forking the setup — every machine reads the same repository and keeps
  its own flags in one gitignored file.
- **Answers, not archaeology.** `workstation status` and `workstation
  selected` say what this machine carries and what is off;
  `nix store diff-closures` says what a switch changed.

Supported: linux x86_64 and macOS arm64 (WSL counts as linux). The only
prerequisite is nix with flakes; the installer ensures it.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/savioserra/workstation/main/install.sh | sh
```

The guarded form (read what runs first) is the recommended one:

```sh
sh -c "$(curl -fsSL https://raw.githubusercontent.com/savioserra/workstation/main/install.sh)"
```

The installer clones to `~/workstation` (`WORKSTATION_CHECKOUT`
overrides) and runs
`workstation init`: a few dialogs prefilled with the detected hostname,
user and home, the linux leg (standalone home-manager, native NixOS or
WSL), the languages, the agent memory, and the first switch.
Every later update is the same one-liner or `workstation apply` after a
`git pull`.

## The verbs

```sh
workstation apply            # switch this machine to what main builds
workstation rollback         # back to the previous generation
workstation add <path>       # turn a capability on  (workstation remove ...)
workstation selected         # this machine's rows: on, off, baseline
workstation setup             # the inquiry again: answers prefilled, languages and memory re-asked
workstation join             # pair Orca here with every reachable machine, both ways
workstation status           # the declared inventory
workstation theme <name>     # pick a theme (`theme list` shows them): nvim follows
workstation help             # the full contract
```

`add`/`remove` take a domain (`editor`, `network`) or a member
(`languages/elixir`) and offer the apply. The flags
live in `hosts/local/machine.json` (gitignored) — edit it by hand if you
prefer; an unknown flag is rejected at eval, a typo never silently
no-ops.

## Agent memory

Hindsight long-term memory for OpenCode, `agent/memory`, off by default;
`workstation init` and `workstation setup` ask where it lives.

| Choice | What runs | Operator step |
| --- | --- | --- |
| off | nothing | — |
| local | a Hindsight server on 127.0.0.1:9077, data in `~/.pg0` | the LLM for fact extraction in `~/.config/hindsight/llm.env` (`HINDSIGHT_API_LLM_PROVIDER`, `HINDSIGHT_API_LLM_API_KEY`, `HINDSIGHT_API_LLM_MODEL`), then `workstation apply` |
| local, served to the tailnet (network on) | the same, at `https://<node>.<tailnet>.ts.net/hindsight` for the other machines | the same |
| remote | the client only, pointed at the URL; setup lists the tailnet's machines at `/hindsight` | the server itself |

## OpenCode from a phone

`workstation setup` (network on) asks to serve OpenCode to the tailnet:
the background server stays up and answers at
`https://<node>.<tailnet>.ts.net/`.

| Step | Command |
| --- | --- |
| pair a phone (the OpenCode app scans the QR) or a browser | `opencode pair --url https://<node>.<tailnet>.ts.net` |
| the server's address and state | `opencode service status` |

## Orca across machines

Orca, the IDE for parallel agents, `agent/orca`, off by default; `workstation
init` and `workstation setup` (network on) ask it. Every machine that runs it
carries the same three pieces: the app, the `orca` CLI and a server on the
tailnet; the app opens windows of the machine's own server, and each machine
reaches every other one as a remote server.

| Step | Command |
| --- | --- |
| pair the machines, every two both ways (after the switch; init runs it) | `workstation join` |
| a machine the tailnet name does not reach over ssh | `workstation join <user>@<host>` |
| this machine's server and its saved machines | `orca status`, `orca environment list` |
| a phone | `orca pair --mobile` |

Agents in Orca's terminals run with the login shell's PATH, so OpenCode there
carries its Hindsight memory.

## Boundaries

- No secret values, provider credentials or vault state in the substrate
  ([docs/secrets.md](docs/secrets.md)).
- Another tailscale install already on the machine stops the apply,
  named — the substrate provisions its own and never removes someone
  else's.
- Ownership and history over time: `home-manager generations`,
  `nix store diff-closures`.

## Documentation

[docs/index.md](docs/index.md) maps the repository and its references;
[AGENTS.md](AGENTS.md) is the contributor contract (checks:
`mise run check`).
