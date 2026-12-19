# Repository instructions

## Goal

Maintain a reproducible workstation source state: a nixpkgs-native
substrate for Linux (WSL counts as linux) and macOS (arm64) — capability
modules declared once, rendered by home-manager, switched by one command.

## Read first

Read the nearest scoped `AGENTS.md` and follow the owning reference:

| Area | Reference |
| --- | --- |
| Navigation / install and daily use | [docs/index.md](docs/index.md) / [README.md](README.md) |
| Lifecycle and capability contracts | [docs/capabilities.md](docs/capabilities.md) |
| Home state law | [docs/home-state.md](docs/home-state.md) |
| Checks and acceptance limits | [docs/testing.md](docs/testing.md) |
| Editor | [docs/nvim.md](docs/nvim.md) |
| Secret handling / tool sourcing | [docs/secrets.md](docs/secrets.md) / [docs/tools.md](docs/tools.md) |
| Writing docs | [docs/AGENTS.md](docs/AGENTS.md) |

## Operating contract

- A capability that names a tool ships the tool: resources-without-runtime (a clone, a symlink or a config with no provisioned, working binary) is a defect, not a documented manual step. Verify must smoke the consumer (`hermes --version`-class checks), not only fingerprints.
- Edit source, not deployed state. Every payload lives with its owning capability under `modules/<domain>/` (module and bytes co-located); home state is declared and linked from the store, never checked in as deployed state. Never implicitly overwrite a clone.
- `workstation` is the sole public lifecycle interface (apply / rollback / update / sync / init / add / remove); the staged write-plane driver it execs is internal, never user-facing.
- Keep domains self-contained: a domain declares its own options; it contributes to another only through an option that domain declares, guarded by its enable; no cross-domain imports.
- Payload stays data: Lua appears only as deployed editor data read as bytes, never executed.
- Deployed tools come from the one nixpkgs input (`nixos-unstable`, the lock is the version surface), or an inline pin where nixpkgs lacks coverage (documented in the owning module); the battery's gate tools come from the same lock.
- Development tooling and tool environments come from mise: a `mise.toml` with its `mise.lock` (versions, per-platform checksums) — the repo root for working on the repo (`mise tasks` lists the loop), a member's own directory for an environment it syncs at run time.
- No unpinned downloads, no `sudo`, no OS-package-manager installation of managed tools.
- Keep language composition in the Neovim profile. Go is an editor toolchain here (no root Go CLI, no services, no Makefiles).
- Never commit generated plugin/Mason/parser/cache/session/history state or secret values. Secret-reference/vault work requires explicit user `/skill:secrets` invocation; authentication stays user-owned.
- The repo is user-agnostic: anyone sets up their own fleet from it. Nothing true of one setup only enters the tracked tree — host or node names, users, home or checkout folders, install paths, tailnet names, the set of machines. Each comes from the machine files, the environment (`$HOME`, XDG, `id -un`), `tailscale status --json` at run time, or a setup dialog.
- The identity gate reds on personal strings anywhere in the tracked tree; `hosts/local/` (the machine's captured identity and settings) is gitignored.
- Phase markers may ride transient comments for cross-phase handover; they
  do not ship in code — no phase-named files, options, config keys or
  commit messages survive to the merged tree.
- Work is done only when its declared surface exists at git HEAD: uncommitted scratch work is not a done state; the reviewer verifies the surface at HEAD before accepting.
- Docs carry only what the code cannot say: purpose, laws across modules, operator steps outside the tree, external constraints, what a lane cannot prove. What the code does is read in the code — no restated values, versions, inventories or settings in a doc; a reason tied to one line is a comment beside that line.

## Required checks

Run checks relevant to the change. Before completion, run all available fast checks:

```bash
mise run check   # the source gates
mise run legs    # every check's and configuration's drvPath
```

Never run fixtures directly against an applied home. Behavioral acceptance
owns isolation: the container E2E for the home plane, the eval gates for the
declared surface. Native Linux and macOS arm64 acceptance stays explicit.

## Change rules

| Change | Required updates |
| --- | --- |
| Tool or Neovim version | `flake.lock` (`nix flake update`) |
| Hermes Agent pin | `hermesRev` + hash in `modules/agent/hermes-pin.nix` |
| Managed Hermes skill | `modules/agent/skills/<name>/`, the `programs.hermes.skills` entry, `modules/agent/verify/hermes.sh` |
| Capability | `modules/<domain>/` (module + payload bytes co-located), tests; a doc only for what the code cannot say |
| Neovim language | the language entry in the language domain's module, lockfiles if needed, behavior case |
| Removed deployed source | drop the declaration: the generation diff removes what the file plane owned |
| New platform condition | canonical asset metadata, capability support, CI/test coverage |
