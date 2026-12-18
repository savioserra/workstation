# Nix substrate conventions (the workstation's nixpkgs-native repo)

- Structure map: `docs/index.md` at HEAD; the laws: `docs/architecture.md`.
- Scope: durable conventions for touching the substrate — the repo shape, the machine file, verification, module rules, pitfalls, settled rulings.

## The repo shape

- `flake.nix` — flake-parts `mkFlake` over `nix/flake/`; ONE nixpkgs input (`nixos-unstable`; home-manager master, nix-darwin and flake-parts' nixpkgs-lib following it), one `perSystem` pkgs per system (`nix/flake/systems.nix`: `import nixpkgs { inherit system; config.allowUnfreePredicate = …; }`, read by every leg through `withSystem`), no overlays, no version floors — `flake.lock` is the tool version surface. Outputs: `workstation.report.<verb>`, `homeConfigurations` (linux leg), `darwinConfigurations`, `nixosConfigurations`, the checks; host keys come from the machine file.
- `modules/<domain>/` — flake-parts modules + payload bytes CO-LOCATED: each file contributes `flake.modules.<class>.<domain>` (home, and `nixos`/`darwin` for a system plane) and `perSystem` packages; the entry imports its feature and member files. `modules/default.nix` lists the domain entries; the plane hubs import every domain and each gates on its own enable. A domain DECLARES its own options (`options.workstation.<domain>.enable`, members `workstation.<domain>.<member>.enable`); there is no central options file and no filesystem walk. A domain contributes to another only through an option that domain declares, guarded by its own enable; no path imports across domains.
- **Tools live with their consumers** and use upstream modules where they exist: foundation = `programs.bash/zsh/direnv` + fd/rg/lazygit/mise/newt; terminal = `programs.eza/starship` + mosh/btop; editor = neovim + its session variables; languages = scoped runtimes; agent = the hermes pin declared IN the module.
- `hosts/{linux,mac}/default.nix` — the system leg modules, applied by `nix/flake/legs.nix` with `importApply { machine; homePlane; }`; machines come from `nix/flake/machines.nix` (`nix/lib/machine.nix`).
- `bin/workstation` — the POSIX shim: resolves the checkout (`--flake` > `$WORKSTATION_FLAKE` > enclosing checkout > `$WORKSTATION_CHECKOUT`, baked into the launcher from the machine file's `checkout`), builds `git+file://<checkout>?rev=<HEAD>` (only when the dir is the git toplevel) with `--override-input machine-files path:<checkout>/hosts/local`; reads are `nix eval`s over `workstation.report.<verb>`, `add|remove` edit `hosts/local/machine.json` with jq, writes delegate to the generation's `nix/lib/switch.nix` driver through env (`WORKSTATION_SWITCH_FLAKE|MACHINE|CHECKOUT`) — the driver carries no repo copy; it builds the activationPackage, runs its activate, and receipts `generation N applied … at <rev>` in `~/.local/state/workstation/switch.log`, the rev parsed from the ref's `?rev=`. `update` = the rolling verb: needs the checkout through the launcher, refuses a dirty tree, `git pull --ff-only` from origin (naming the ahead count and the fix on failure), re-points the flake ref to the new HEAD, execs the apply; the lock moves with origin's commits. Lifecycle routines (`workstation.routines.<event>.<name>`, `nix/modules/routines-home.nix`): `teardown` before the incoming activation (stops the switch on failure), `activate` after it. `WORKSTATION_WORKTREE=1` builds the working tree.
- `nix/report.nix` — one home eval; attribution per capability from `options.<x>.definitionsWithLocations`.
- `tests/nix/` — the CONTAINER E2E (`run-container.sh`, `e2e.nix` driver, `e2e-home.nix` persona, `e2e-selections*.nix` flag modules). The VM lane sits outside the battery (no nested KVM on cloud hosts); system planes stay eval-only.

## The machine file

`hosts/template/machine.json` is the TRACKED template (`host`, `user`, `home`, `system`, `settings` with TEMPLATE placeholders). `workstation init` seeds `hosts/local/` (gitignored) from it and captures the machine there (whiptail, prefilled from detection; `checkout` recorded); `settings` is a raw home-manager option tree applied as a module, so the module system validates every flag. The identity gate reds on personal strings in the tracked tree (doc examples as `<user>@<host>`).

- The machine files reach the flake as a non-flake input `machine-files = { url = "path:./hosts/template"; flake = false; }` (relative path inputs need nix ≥ 2.26): the template is the default (CI evals the TEMPLATE keys), the shim overrides it with `path:<checkout>/hosts/local`. A `path:` input copies the directory as-is, so gitignored files ARE visible through the override while a `?rev=` build of the repo excludes them and all work in progress. Nix DROPS `self.rev`/`self.dirtyRev` once any input is overridden (the lock is modified), so under the override `self.rev` evaluates to the fallback — name the commit from the ref the launcher built (`?rev=`), keeping `workstation.rev = self.rev or …` only for override-free evals (CI). Never stage `self` (or the rev) inside a generation, or every commit changes it. The override prints a 'not writing modified lock file' warning on stderr; stdout stays clean.
- Keep machine data UNTRACKED, never as modified tracked files: a dirty tracked file blocks `git pull` (rebase-configured pulls refuse any unstaged change), and stash-based workarounds misfire — `git stash push` that finds nothing creates no stash, so an unconditional `pop` applies an older UNRELATED stash, and `stash push --` with no paths stashes every change. If a script must stash, stash only when `git diff --quiet -- <paths>` says dirty, record `refs/stash` after the push, pop only that one, and fail loudly on a pop conflict.
- New tracked files must be git-added (`git add -N` suffices) before any `nix eval` of the repo sees them.
- When a landing changes the machine-file SHAPE or location, move each host with a one-off out-of-repo step: back up, `git checkout --` the tracked copies, pull, restore into the new place, apply, prove (references/architecture-review.md, 'Implementing the ruled steps').
- Selection: `workstation add|remove <path>` sets/drops `settings.workstation.<path>.enable` (validated against `workstation.report.selectable`); `workstation selected` renders on/off/baseline per path. Domains default ON, `network` and language members OFF, foundation is baseline (no enable).

## Verification

- Battery: `sh .github/scripts/check.sh` with nix + the flakes `NIX_CONFIG` — identity gate, history-prose gate, ShellCheck over `bin/ modules/ .github/scripts/ tests/ hosts/` + `install.sh`, the shim dispatch test, the report eval gate. Put shellcheck and nixfmt on PATH or the gates silently skip.
- check.sh does NOT eval the legs: eval `nixosConfigurations.TEMPLATE`, `darwinConfigurations."TEMPLATE@TEMPLATE"`, `checks.x86_64-linux.e2e-home`/`e2e-driver` yourself; prove real host keys on a scratch copy with the machine files overlaid.
- **Behavioral proof is the container E2E over the substrate's own surface** — no byte goldens, and no assertion about a shipped feature: the test surface is the mechanics (lifecycle, gating, the pick, the switch driver, the routine registry, the shell wiring order, the guards).
- **Convergence proof on a standalone-HM leg**: `readlink -f` of the home-manager profile (`~/.local/state/nix/profiles/home-manager`, else `/nix/var/nix/profiles/per-user/<user>/home-manager`) string-equals the `activationPackage` built from `git+file://<checkout>?rev=<HEAD>` with the machine-files override, plus the switch.log receipt at that rev — nothing else runs at deployment time.
- Format before landing: nixfmt (RFC 166) over every tracked and new `.nix`.

### Proving a teardown

- Generations: the real host key built twice from the working tree — as-is, and with a scratch machine dir (`cp -a hosts/local`, jq `.settings.workstation.<cap>.enable = false`) via `--override-input machine-files path:<scratch>`; `ls <gen>/workstation-routines/teardown/` on both — the name present in the first, absent in the second.
- Container: `docker run --rm --init -v /nix:/nix:ro` plus read-only seeds of the state the routine acts on (a `git clone --shared` of the real checkout, the program's dependency dirs copied in); procps and git from the store on PATH.
- Stub incoming generation: a dir with a no-op `activate` and `workstation-routines` → the capability-off generation's tree; `~/.local/state/nix/profiles/home-manager` → `home-manager-2-link` → the stub, for the receipt.
- Run: `WORKSTATION_SWITCH_HOME_GEN=<stub> <patched gen>/home-path/bin/workstation-switch apply` — the driver runs its baked outgoing teardown exactly as a real switch, with no `/nix` write.
- Cases: each refusal (switch stops, stub activate absent, state intact), success (state gone, operator data present, receipt), rerun (idempotent skip), a partial remainder.
- Host-side: only the refusal guards, each pre-checked in the same command before the routine runs.

## Module conventions (nixpkgs-idiomatic)

- No `with`, no `rec`, no `<nixpkgs>`, no `builtins.getEnv`, no `fetchTarball`.
- Options: explicit type + description; `lib.mkEnableOption` (default-on via `// { default = true; }`); `lib.mkIf`/`lib.mkMerge`; `assertions` for validation; `pkgs.stdenv.hostPlatform.isDarwin`, never the deprecated `stdenv.isDarwin`.
- Shell init through upstream `programs.*` with `lib.mkOrder`; env through `home.sessionVariables`; rc snippets as nix strings (references/nix-module-system-pitfalls.md).
- `home.backupFileExtension = "hm-backup"` in the home plane (every leg; no leg-specific `home-manager.backupFileExtension`): standalone home-manager otherwise REFUSES a first switch over any existing unmanaged file (a distro `.bashrc`) — the CLI's `-b` is not in play under the launcher.
- Activation hooks print ONE message per outcome: a wrapper `|| echo "… failed"` around a program that already explained itself contradicts it; use `|| true` and let the program speak.
- Removing a deployed file = dropping its declaration; the generation diff removes it. Paths the file plane never owned are the operator's — no tombstone lists.
- No prose in code: terse what-it-does headers only.

## Principles

- **Switch-time push, not streaming**: consumers are notified once per switch (the theme module re-points a token path each generation). Nothing polls.
- **Build proofs are container proofs**; hermeticity claims are verified by tampering (a checksum-modified input must FAIL).
- **A package that names a tool ships the tool** — only invoking the tool proves it.
- **A generation is a commit**: built from `?rev=<HEAD>` plus the machine files; a docs-only commit leaves home and darwin generations byte-identical (prove a contract change with a scratch clone: build, commit a doc edit, rebuild, compare outPaths; a dirty edit must not move the `?rev=` build).

## Pitfalls that cost hours

- **Verify against the FILE, never the transcript, before editing a 'corrupted' string**: tool output passes a display scrubber that masks literal patterns. `python3 -c "print(pattern in open(f).read())"` settles it.
- `nix eval --raw` on an unbuilt output returns the path string without building — use `nix build --no-link --print-out-paths`.
- `lib.generators.toLua` emits a bare table — a lua module file needs `return `; the composed case is the editor's own to run, not the substrate's to assert.
- Eval-time file reads (`builtins.readFile`) must take repo paths, never derivations: a derivation is import-from-derivation and the darwin leg's eval on the x86 runner dies on `Required system: aarch64-darwin`.
- A test asserting repo state (the machine file still TEMPLATE) must build that state in its own fixture.
- **CI is the release gate**: `release.yml` re-runs CI before publishing a tag; `gh` needs a checkout cwd.
- **`git checkout -- <file>` reverts to HEAD, not to your pre-edit state**: after a landing, HEAD already carries the just-committed line, so a checkout meant to undo a probe edit restores the committed bug and the eval keeps failing on the same line. Undo working-tree edits with the patch tool, and after any checkout re-grep the file for the line under test before re-running the eval.

## Settled rulings (do not re-litigate)

- **One channel, no overlays, no floors** — nixos-unstable carries every tool. The inline-pin exception (the hermes checkout) is declared in its owning module.
- **The operator surface is one verb** — `workstation init` / `apply` / `add|remove`; leg-native verbs never appear in user-facing flows.
- **Host-side experimentation is host-local**: payload edits stay UNCOMMITTED in the working copy and stay OUT of the generation (applies build the committed HEAD); `WORKSTATION_WORKTREE=1` deploys them on request; land only the operator's verdict.
- **No verify lane at all**: store paths and nixpkgs guarantee the bits, so a shipped tool's presence is never asserted; the container e2e covers the substrate's mechanics only. The update converges state — the hermes checkout ensure is a state convergence, not a verification.
- **Homebrew on darwin is a managed dependency** via nix-homebrew (pinned brew, autoMigrate); the darwin leg never runs brew update/upgrade on activation (references/host-first-switch-macos.md).
- **system-manager for standalone-linux daemons is TBD**: adopt it only when it carries the NixOS service module the domain needs (check `nix/modules/upstream/nixpkgs/` in its source) — otherwise it re-declares the same hand-written unit, adds a root switch and a live transport first switch for no gain.
