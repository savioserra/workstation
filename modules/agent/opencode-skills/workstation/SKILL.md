---
name: workstation
description: "Use when changing the workstation repository: the nix flake, a capability domain under modules/, the machine file and selection, the launcher shim, the switch driver and its routines, the tests or the docs. Architecture map, domain anatomy, verification loop, conventions, module-system pitfalls."
---

# Workstation repository

## Read first

| Need | Source |
| --- | --- |
| The contract, the change rules | `AGENTS.md` |
| The tree and its references | `docs/index.md` |
| Invariants, the client law | `docs/architecture.md` |
| Selection, declaration, lifecycle routines, the teardown law | `docs/capabilities.md` |
| The lanes: what each proves and cannot | `docs/testing.md` |
| Tool sourcing, moving versions | `docs/tools.md` |
| Writing docs | `docs/AGENTS.md` |
| Module-system idioms and traps | `references/module-system.md` |

## Architecture

| Part | Where |
| --- | --- |
| The flake: flake-parts, one nixpkgs input, the lock as the version surface | `flake.nix`, `nix/flake/` |
| Planes: home (home-manager, every leg), system (NixOS, nix-darwin) | `nix/flake/planes.nix`, `nix/modules/`, `hosts/{linux,mac}` |
| Capability domains: options, members, payload bytes co-located | `modules/<domain>/`, listed in `modules/default.nix` |
| Module helpers: the enable and its gate, guarded contributions, payload scripts | `nix/lib/capability.nix`, `nix/lib/payload.nix` |
| The machine: identity + `settings` (a home-manager option tree), the `machine-files` input | `hosts/template/machine.json`, `hosts/local/` (gitignored), `nix/lib/machine.nix` |
| Reads: pure evals over `workstation.report.<verb>` | `nix/report.nix`; `workstation status`, `workstation selected`, `workstation capabilities <domain>` |
| Writes: the generation's switch driver, the `switch.log` receipt | `nix/lib/switch.nix` |
| Routines: outgoing teardowns whose owner the incoming generation has off, or whose key it lacks, before the activation; incoming activates after | `nix/modules/routines-home.nix`, `routines-system.nix` |
| The launcher: POSIX sh, checkout resolution, verb dispatch, init/setup dialogs | `bin/workstation` |

## Domain anatomy

```nix
{ wsLib, ... }:
{
  imports = [ ./feature.nix ];
  flake.modules.homeManager.<domain> =
    { config, lib, pkgs, ... }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
    in
    ws.capability [ "<domain>" ] {
      description = "…";
      default = true;
      options = { };  # under workstation.<domain>
      config = { };   # gated on every enclosing enable
    };
}
```

| Need | Shape |
| --- | --- |
| A member: path `<domain>/<member>`, its own enable | `ws.capability [ "<domain>" "<member>" ] { … }` in a feature file |
| A contribution to another domain | an option that domain declares, under `ws.whenOn "<owner>"` |
| A tool | upstream `programs.<x>` when home-manager has it, else `home.packages` |
| A payload script | `files/<x>.sh` through `ws.script { name; file; inputs; prelude; }`; the prelude sets variables, the payload asserts them (`: "${x:?the prelude sets x}"`) |
| A user service | `systemd.user.services` on linux legs, `launchd.agents` on darwin |
| A server holding live sessions | `Unit.X-SwitchMethod = "keep-old"`: a switch leaves it running |
| An HTTPS path on the tailnet | `workstation.network.serve.<name> = { path; target; }` under `ws.whenOn "network"`; the network domain owns the activation and the teardown |
| State created outside the file plane | a teardown routine beside its setup, idempotent, landed before the capability can leave |
| A version nixpkgs lacks | an inline pin in the owning module |
| A tool environment synced at run time | the member's own `mise.toml` + `mise.lock` (a python environment adds its `uv.lock`), run with the user's global mise config out of scope |
| A development tool | the root `mise.toml` + `mise.lock`; a step of the loop as a mise task |
| A machine-level choice | a whiptail step in `bin/workstation` init/setup, persisted under `settings` |
| A conditional part of a module | `lib.mkMerge [ … (lib.mkIf cond { … }) ]`, never `//` on module config |

## The loop

1. New files: `git add -N <file>` before any eval sees them.
2. Format: `mise run fmt` (the lock's nixfmt, RFC 166, over the tracked `.nix`).
3. Battery: `mise run check` — the gate tools build from the flake's lock. Run it as its own statement: a `| tail` before `&&` masks its exit code.
4. Legs: `mise run legs` — every check's drvPath and every configuration the flake emits, for the template machine and `hosts/local`; exit 1 names each failing leg. Darwin legs from a darwin fixture machine through the same override.
5. A machine's generation: `nix build --no-link --print-out-paths 'git+file://<checkout>#homeConfigurations."<user>@<host>".activationPackage' --override-input machine-files path:<dir>` — one call builds and prints; a second eval re-reads a dirty tree. Read the built tree (`<gen>/home-files/…`, `<gen>/workstation-routines/`): the built file is the proof, never the option value.
6. Fixture machines: `hosts/local` copied to a scratch dir, `settings` edited with jq, built with the override — one fixture per mode or platform the change branches on.
7. Shim changes: `.github/scripts/shim-dispatch.sh` (stub nix, stub whiptail) — every stub answers every dialog kind the shim asks, checklist answers quoted, stub `case` patterns most-specific first.
8. Switch driver changes: `nix build -L .#checks.x86_64-linux.switch-driver`, one numbered case per bug, red against the driver before the fix.
9. Behavior: `tests/nix/run-container.sh` builds `git archive HEAD` — commit locally first; run it alone.
10. Refactors: a drvPath per leg on HEAD and on the working tree, then `diff`; a reordering-only move proven with `python3 scripts/order-only-proof.py <old.drv> <new.drv>` (this skill's `scripts/`) ending `RESULT OK`.
11. Landing: one atomic conventional commit; a new gate or test case mutation-tested (plant the fault, see it red).

## Gates and conventions

- Test surface: the substrate's mechanics — lifecycle, gating, selection, the switch driver, routines, shell wiring order, guards; never a shipped tool's presence or output.
- History-prose gate: no dates, ticket ids or history words anywhere in the tracked tree, comments and the gate's own source included; a functional date pin goes through a lockfile.
- User-agnostic: no host names, users, home or checkout folders, install paths, tailnet names, addresses or machine sets in the tracked tree or a design, prose included; each from the machine files, `$HOME`/XDG, `id -un`, `tailscale status --json` or a setup dialog; examples as `<user>@<host>`.
- Docs and comments: tables, bullets, commands; noun-phrase fragments; the current world only; no restated values or inventories — the owning path or the command that answers.
- No backward compatibility: a shape change breaks cleanly; existing machines move by a one-off outside the repo.
- Nix: no `with`, `rec`, `<nixpkgs>`, `builtins.getEnv`, `fetchTarball`; `pkgs.stdenv.hostPlatform.is*`; strict `attrsOf`; every gated option declares a default.
- `self.rev` vanishes under `--override-input`: the applied commit comes from the ref's `?rev=`.
- `''` closes a Nix indented string: an empty shell string inside one is `""`.
- Orca fleet (`agent/orca`, `workstation join`): the lessons live in `references/orca-fleet.md` — the Electron serve runtime, root/AppArmor no-sandbox, the supervisor brake, checksum-gated orcad templates, `serve`-written CLI links, and the ssh async-stdin trap.
