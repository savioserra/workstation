# Workstation architecture

Declared state and two clients: the capability modules under
`modules/<domain>/` declare, home-manager and the NixOS / nix-darwin legs
render, `bin/workstation` reads with `nix eval` and writes through the
generation's switch driver.

## Invariants

- **Two targets.** mac and linux. A linux machine selects standalone home-manager, native NixOS or WSL as its leg; only the system legs export a system configuration.
- **The machine is captured once.** `workstation init` writes `hosts/local/machine.json`, gitignored; a native NixOS or WSL machine may add its hardware and boot module as `hosts/local/nixos.nix`. The identity gate reds on personal strings in the tracked tree.
- **Flags are options.** The machine's `settings` is a home-manager option tree; the module system validates every flag.
- **Domains own their options.** A domain contributes to another only through an option the other declares, guarded by its enable.
- **Resources-without-runtime is a defect.** A capability that names a tool ships the tool; verify smokes the consumer.
- **Reads never mutate.** Every read verb is a pure eval over `workstation.report`; mutation is a switch — an atomic generation, its rollback, the `switch.log` receipt.
- **Verification is behavioral.** Container activation, consumer smokes, eval assertions; no byte-goldens, no re-record rituals.
- **A hot home stays untracked** ([home state](home-state.md#hot-home-scope-law)).

## The client law

- `bin/workstation`: plain POSIX sh — resolve the checkout, dispatch the verb, exec; the resolution order and the verbs: `workstation help`.
- A switch builds the checkout's committed `HEAD` with the machine files of its working tree: uncommitted payload work never deploys unless `WORKSTATION_WORKTREE=1` asks for it.
- A read with no resolvable flake fails closed, naming the fix.
- The dispatch contract in CI: `.github/scripts/shim-dispatch.sh` (a stub nix).
