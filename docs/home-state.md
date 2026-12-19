# Home state law

Home state is nix: home-manager links every declared target from the
store; `workstation` owns activation and rollback. Authentication,
sessions and provider state stay user-owned.

## Declarations

- Declaration and payload together under `modules/<domain>/`; the generation links every target atomically.
- Two capabilities claiming one home target fail the eval — never a silent merge.
- Repository `AGENTS.md` files are instructions, never payload.

## Hot-home scope law

The file plane never tracks a hot home — a directory a running program
mutates between switches (`~/.config/opencode`): tracked state there
fights the program's writes. One declarative carve-out:

- **Managed leaves**: declared files (skills, the theme render) as read-only store links; an in-place edit is replaced at the next switch.

Everything else under a hot home — checkout internals, tool stores,
dependency closures, profiles, memories, sessions — stays untracked.

## Mutable targets

- A target a running program rewrites is never byte-compared: it seeds from a pinned baseline through an activation merge and stays the program's between switches.
- The operator's per-machine shell lines: `workstation.foundation.shell.extras` in the machine file's settings, the last lines of the rc files, re-rendered by every switch — operator preferences hold across applies by construction.

## The state root

`~/.local/state/workstation`: runtime state only — never source, never in
the checkout or Git.

## Removal

- A `home.file` entry dropped from the declarations: removed by the next switch (the generation diff).
- Activation state a capability created: removed by its teardown routine, run by the outgoing generation before the switch that drops it ([lifecycle routines](capabilities.md#lifecycle-routines)).
- Paths neither the file plane nor a teardown owns: the operator's; the substrate never deletes them.
