# Capability and lifecycle contracts

The laws a capability module keeps. The modules are the inventory:
`workstation selected` lists every capability and its state on this
machine, `workstation capabilities <path>` answers what one declares.

## Selection

| Rule | Contract |
| --- | --- |
| Paths | `<domain>` or `<domain>/<member>` → `workstation.<domain>.enable`, `workstation.<domain>.<member>.enable` |
| Validation | the module system: an unknown option or a wrong type fails the eval, never a silent no-op |
| Members | deployed iff the domain and the member are on; `add <member>` turns its domain on |
| Baseline | `foundation`: no enable option |
| Storage | `settings` in `hosts/local/machine.json` (gitignored), a home-manager option tree |

## Declaration contract

- A domain file: a flake-parts module contributing `flake.modules.<class>.<domain>`; the contribution is the registration.
- The gate: `ws.capability [ "<domain>" "<member>" ] { … }` — the enable option at the path, `config` gated on every enclosing enable (`nix/lib/capability.nix`).
- Another domain's surface: only through an option that domain declares, wrapped in `ws.whenOn "<domain>"`; no imports across domains.
- Payload bytes beside the declaring module, copied into the store at eval.
- No ordering between capabilities beyond the ordered surfaces: activation entries (`lib.hm.dag`), shell lines (`lib.mkOrder`), the lifecycle routines.

## Lifecycle routines

A routine: `workstation.routines.<event>.<name>`, registered by the module
owning the state it touches, inside its capability gate. The run order
and the failure handling: `nix/lib/switch.nix`.

- `teardown`: the undo of a capability's activation state (units, clones, copied trees), declared beside its setup hook, idempotent.
- A teardown names its `owner` (a capability path) and optionally a `key` (the identity of the state it undoes); it runs when the incoming generation has the owner off, or carries no teardown of that owner with the key. The name is a label: a rename never runs one.
- A teardown under a domain-level owner carries a key: a domain's features can leave while the domain stays on.
- A teardown ships before its capability leaves: only a generation that carries it can run it.
- A teardown removes only what its capability's activation created; operator data stays.
- `activate`: what a switch leaves consistent with the incoming generation (smokes, reloads, restarts); a server holding live sessions keeps them — the routine reports or defers, never kills them.

## Payload rule

Payload stays data under its owning capability — no per-capability code
hooks, no payload execution. Anything requiring host execution is a pinned
derivation, an activation script, or a verify assertion.

## Verification requirements

- Versions through the configured environment.
- Fonts through host registration or cache visibility.
- Neovim imports by a successful startup with the composed profile.
- Languages with real files, parsers and attached LSP clients.
- Formatters by on-disk output.
- The agent stack on every host, ending in the `hermes --version` consumer smoke — an absent or broken runtime is provisioning drift, never a documented state.
- Directory existence: supporting evidence, never proof.
