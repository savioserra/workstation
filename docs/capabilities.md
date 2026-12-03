# Workstation capability and lifecycle reference

Declared state is native nix/home-manager: one module per capability domain
under `modules/<domain>/`, module and payload bytes co-located. Reads are
`nix eval` over `workstation.report.<verb>`. Nothing here describes a
surface before its owning commit lands it.

## Dependency direction

```text
flake.nix               (flake-parts mkFlake over nix/flake)
  -> nix/flake/machines.nix  (nix/lib/machine.nix: hosts/local/machine.json, identity + settings)
  -> nix/flake/planes.nix    (flake.modules.<class>.workstation: nix/modules)
  -> nix/flake/legs.nix      (home, linux, mac builders; withSystem pkgs)
  -> nix/modules          (the plane cores: workstation-home, routines-home, workstation-system, host, routines-system)
  -> modules/default.nix  (the domain entries: flake-parts modules contributing flake.modules.<class>.<domain>)
  -> nix/report.nix       (workstation.report.<verb>: one home eval)
  -> nix/lib/switch.nix  (the composed write plane: verb scaffold + routine runner, switch.log receipt)
  -> hosts/{linux,mac}    (the system legs)

bin/workstation (POSIX sh: flake resolution, verb dispatch)
  reads:  nix eval --json <flake>#workstation.report.<verb>
  select: workstation add|remove <path>  (hosts/local/machine.json settings via jq,
          validated against workstation.report.selectable)
  writes: workstation apply  (execs the staged switch driver)
```

- Reads are pure `nix eval`; mutation is `workstation apply`.
- `bin/workstation` is the sole entry point.
- `modules/**/*.lua` are data payload files, read as bytes, never executed.

## Capability selection

The machine file `hosts/local/machine.json` (gitignored, seeded from
`hosts/template/`) carries the identity and `settings`, a home-manager
option tree applied as a module.

```json
{
  "host": "<host>",
  "user": "<user>",
  "home": "<home>",
  "system": "x86_64-linux",
  "settings": {
    "workstation": {
      "network": { "enable": true },
      "languages": { "go": { "enable": true } }
    }
  }
}
```

| Rule | Mechanism |
| --- | --- |
| Paths | `<domain>` or `<domain>/<member>`: `workstation.<domain>.enable`, `workstation.<domain>.<member>.enable` |
| Validation | the module system: unknown option and wrong type fail the eval |
| Defaults | each enable option's default: domains on, `network` and language members off |
| Members | deploy iff `domain.enable && member.enable`; `add <member>` turns a disabled domain on |
| Baseline | `foundation` has no enable option |
| Reads | `selected` serves `workstation.report.selections`: per path `on`/`off`/`baseline` and the option description |

## Module boundaries

| Module | Contract |
| --- | --- |
| `bin/workstation` | Launcher shim: flake resolution order, verb dispatch, exit codes (dispatch gate: `.github/scripts/shim-dispatch.sh`) |
| `nix/lib/machine.nix` | The machine file: identity, the flake keys (`homeKey`, `systemKey`), `settings` and `workstation.machine` as home modules |
| `nix/modules/routines-home.nix`, `nix/modules/routines-system.nix` | The routine registry: `workstation.routines.<event>.<name>`, the routine tree at every generation's root ([Lifecycle routines](#lifecycle-routines)) |
| `modules/default.nix` | The domain entries (flake-parts modules) |
| `modules/<domain>/<domain>.nix` | The domain entry: its options and declarations as `flake.modules.homeManager.<domain>`, gated on `workstation.<domain>.enable` (members also on their own flag); imports its feature and member files |
| `nix/report.nix` | The read verbs from one home eval: rows from the option tree, attribution from `definitionsWithLocations` |
| `nix/lib/capability.nix` | The module helpers, imported by relative path: `capability` (the enable option + its gate over every enclosing enable), `whenOn` (a contribution guarded by the owning domain's enable), `themeTokens` (the theme palette per theme); the payload helpers ride along |
| `nix/lib/payload.nix` | The payload helpers, free of the module system: `script` (a payload file as a program) |
| `nix/lib/license.nix` | The secrets domain's unfree acceptance (the 1Password CLI): one predicate, applied once in `nix/flake/systems.nix` (the per-system pkgs every leg reads) |
| `modules/agent/hermes-*.nix` | The agent domain's hot-home surfaces: managed skill leaves (`hermes-skills.nix`), the checkout ensure (`hermes-pin.nix`), the config.yaml ensure (`hermes-toolsets.nix`), authored plugins (`hermes-plugins.nix`), the skin (`hermes-skin.nix`), the gateway restart (`hermes-gateway.nix`) |
| `modules/<domain>/` payload dirs | Payload assets (`files/`, verify scripts), co-located with the declaring module |
| `modules/theme/themes/*.nix` | The themes (`dark`, `light`): appearance + a `#rrggbb` palette per role — nix data typed by `workstation.theme.themes` |

## Declaration contract

- One flake-parts module per domain file, contributing `flake.modules.<class>.<domain>`;
  the plane hub (`nix/flake/planes.nix`) imports every domain of its class
  (system-plane toolchains ride `workstation-system.nix` / `home.packages`).
  The contribution IS the registration; duplicate options fail the eval.
- Module shape: `{ wsLib, ... }: { flake.modules.homeManager.<domain> = { config, lib, pkgs, ... }: let ws = wsLib.capability { inherit config lib pkgs; }; in ws.capability [ "<domain>" "<member>" ] { … }; }`:
  the enable option at the path, `config` gated on every enclosing enable;
  a contribution to another domain's option rides `ws.whenOn "<domain>" { … }`.
- Payload bytes live beside the module and are copied into the store at
  eval.
- A capability declares, natively:
  - **file/symlink surfaces** — `home.file` entries with store-path sources
    (intra-home links through `mkOutOfStoreSymlink`);
  - **tools** — packages of the one nixpkgs input; the remaining pins
    declare inline: the hermes
    checkout as the flake's `hermes-agent` input;
  - **dir claims** — a store tree linked at a home target; overlapping
    targets compose into one derivation;
  - **shell init** — upstream `programs.bash` / `programs.zsh` /
    `programs.starship` / `programs.eza` / `programs.direnv`; ordered
    lines ride `lib.mkOrder` on `initExtra` / `initContent`, env rides
    `home.sessionVariables` (`.profile`, `.zshenv`);
  - **activation scripts** — hot-home and mutation surfaces, sequenced with
    `lib.hm.sequence`;
  - **the switch driver** — the one system-ordered surface: its tail writes
    the receipt; the theme activation seeds the pick and reloads the
    theme consumers;
  - **the routine registry** — `workstation.routines.<event>.<name>`
    (teardown, activate): module-registered shell routines the driver runs
    around every switch ([Lifecycle routines](#lifecycle-routines)).
- No inter-capability ordering graph exists: store closure has no apply
  order. The only ordered surfaces are the ones above.

## Capability graph

Declared data on each module (its domain), consumed by the report:

```text
base       foundation
fonts      fonts
languages  languages/elixir, languages/go, languages/node, languages/typescript (member capabilities)
editor     nvim (+ languages: typescript, elixir declare editor entries)
terminal   terminal, terminal/tmux (member capability)
theme      theme
agent      agent
secrets    secrets
```

Domain order is lifecycle order; an unpinned domain name renders appended
and sorted, never hidden.

## Capabilities

### `foundation`
- bash and zsh (`programs.bash`, `programs.zsh`), `~/.local/bin` on
  PATH (`home.sessionPath`), direnv + nix-direnv (the bash hook after the
  prompt init).
- `workstation.foundation.shell.extras` (types.lines, default ""): the
  operator's per-machine rc lines (`settings.workstation.foundation.shell.extras`
  in the machine file), the last lines of `.bashrc` and `.zshrc`.
- Tools, all nixpkgs: fd, ripgrep, lazygit, mise, newt (whiptail, the
  shim's install-time UI).
- The tailscale transport (`workstation.network.enable`;
  `services.tailscale` on the system legs through `flake.modules.{nixos,darwin}.network` in `modules/network/network.nix`; on standalone linux the
  `workstation-tailscaled` activation: the substrate's systemd unit; a
  package, snap or foreign unit already owning tailscaled stops the
  provision, named; off retracts the unit only). The
  machine file's `workstation.network.enable = false` turns the transport off.
- Hosts: all.

### `fonts`
- JetBrainsMono Nerd Font from nixpkgs (`pkgs.nerd-fonts.jetbrains-mono`);
  fontconfig enabled.
- Targets: linux `.local/share/fonts/JetBrainsMonoNerdFont`, darwin
  `Library/Fonts/JetBrainsMonoNerdFont`.
- Verify: the deployed font dir (the container E2E asserts it). Hosts: all.

### `languages`
- The domain owns the mise plane: the global config
  (`~/.config/mise/config.toml`, a read-only store link — the enabled
  members' pins compose its `[tools]` table), the cd activation in
  bash/zsh (after the direnv hook, before the operator extras) and the
  `mise install` activation (best-effort; mise's auto-install on use is
  the backstop).
- Toolchains install from the pinned registry versions into
  `~/.local/share/mise`; project-level pins belong to each repo's
  `.mise.toml`/`.tool-versions`.
- Prebuilt toolchain binaries need a glibc host; the linux system leg
  enables nix-ld for them.
- Verify: the config pins and the installed tools (the container E2E
  asserts both). Hosts: all.

### `node`
- mise pin `node = "24.22.2"` in the global config; `.node-version`
  derives from the pin (one source).
- Verify: the config pin, the installed tool and `.node-version` (the
  container E2E asserts all three). Hosts: all.

### `agent`
- The hermes runtime pin: `hermesRev` + hash in
  `modules/agent/hermes-pin.nix` (`fetchFromGitHub` → `programs.hermes.pin`); the
  checkout `~/.hermes/hermes-agent` ensured to the pin by activation —
  clone/fetch only when absent or clean-and-behind, never touching a dirty
  or runtime-advanced tree (the hot-dir law: activation mutates, the file
  plane never tracks).
- The interpreter: `pkgs.python314`, floored at the release the pinned
  rev's `pm/lock.json` carries (the eval dies loud naming both versions on
  a mismatch), claimed at `.local/opt/hermes/python`.
- The launcher: `programs.hermes.package` at `.local/bin/hermes`; resolves
  the interpreter and checkout from `$HOME` at run time, runs the
  interpreter isolated, fails closed with a named message.
- Theme (theme domain on): `~/.hermes/skins/workstation-<theme>.yaml` per
  theme from `ws.themeTokens`; the pick sets `display.skin` through
  `hermes config set` ([theme](theme.md)).
- The deployed pin manifest `.local/opt/hermes/pin.json` — the verify
  anchor.
- Plugins: `programs.hermes.plugins` — one store entry symlink at
  `~/.hermes/plugins/<name>`, listed in `plugins.enabled` by the
  config.yaml ensure. `questionnaire` (`modules/agent/plugins/questionnaire`):
  the `questionnaire` tool (one form) and the `multistep` tool (steps with
  `when` gates) — full-screen curses views (store `python3`, newt's palette)
  in a `display-popup`, through the store `tmux` on the default socket,
  on the most recently active client (the pane's session when the agent
  host runs in a pane; every client for the gateway).
  - Screens: a field (the question, its input, `<Back>` `<Next>`
    `<Cancel>`); a step's review (a label/value table, Enter changes an
    answer, `<Back>` `<Next>`/`<Submit>` `<Cancel>`); `<Cancel>` or Esc
    asks before discarding.
  - Inputs: text word-wrapped as typed; password masked; number checked;
    confirm, select, radio, multiselect as lists; message; document as a
    scrollable pager; labels wrapped and rows clipped to the dialog width.
  - Answers: password answers as 0600 file paths; no deadline
    (the executor's tool deadline lifted through the tool's deadline floor);
    every submit saved as `~/.hermes/cache/questionnaire/answers/<stamp>-<form>.json`
    (0600, secret paths only); hidden with no tmux client attached.
- Tool search: `programs.hermes.toolSearch` (default `off`) →
  `tools.tool_search.enabled` through `hermes config set` at apply; `off`
  keeps every tool in the session's tool list, the plugin tools included.
- Skills: `programs.hermes.skills` — one store entry symlink per target
  profile (`default` → `~/.hermes/skills`; named →
  `~/.hermes/profiles/<name>/skills`). The skills parent stays hot
  (`skills_sync` seeds bundled skills; the curator archives there; a
  declared name the pinned tree bundles fails the eval). `secrets` is
  authored at `modules/agent/skills/secrets`; `workstation` (the substrate
  dev workflow + references) is authored at
  `modules/agent/skills/workstation`; `hsql` is generated from the
  harlequin derivation by `hsql --skill` at build time.
- Verify: `modules/agent/verify/hermes.sh` — checkout at the deployed pin,
  store-symlink skills, interpreter, launcher `--version` consumer smoke;
  full-stack or exit 1. It runs as the activate routine `verifyHermes`:
  every switch smokes the consumer, and the served skill names are the
  option tree's. Hosts: all.
- The gateway restart: the activate routine `restartHermesGateway`
  (`modules/agent/hermes-gateway.nix`) — `hermes gateway restart --detach`
  when the gateway's start inputs moved (checkout HEAD, served plugins, cli
  toolsets, disabled MCP servers), recorded at
  `~/.local/state/workstation/hermes-gateway.inputs`; idle gateway only —
  live sessions get the restart's own y/N on a tty, a named deferral
  without one or inside the gateway's process tree; no running gateway
  starts none.
- Runtime-extended state the capability never freezes: the pm-managed
  dependency closure, the tool store (`~/.hermes/tools/…`), the gateway's
  service and state, profiles. Updates go through the pin: bump the
  `hermes-agent` rev; the interpreter floor re-derives from the new rev's
  `pm/lock.json`.

### `go`
- mise pin `go = "1.27.3"` in the global config.
- Verify: the config pin and the installed tool (the container E2E
  asserts both). Hosts: linux/macOS.

### `elixir`
- mise pins `elixir = "1.20.5-otp-28"` + `erlang = { 28.5.0.8, compile = false }`
  (elixir pinned to an otp-28 prebuilt build — 1.18.x ships none; erlang
  prebuilt platforms only, never a kerl source build).
- Verify: the config pins (the container E2E); own Mason expectations and
  the plugin module through nvim leaf helpers. Hosts: all.

### `typescript`
- mise pin `pnpm = "12.9.0"` in the global config.
- Verify: the config pin (the container E2E asserts it); own Mason/plugin
  surface. Hosts: all.

### `secrets`
- `pkgs._1password-cli` (unfree — the
  acceptance is `nix/lib/license.nix`, named and scoped); the op env
  (`workstation.secrets.envFile`, default `/etc/workstation/secrets.env`)
  sourced from the session variables.
- Verify: record + `--version` only, never account or vault state. Hosts:
  all supported.

### `nvim`
- The editor payload (`files/.config/nvim/**`) deployed by the editor
  domain's activation (`deploy-nvim-config`): managed paths overwrite,
  the paths the previous deploy managed that the tree dropped are
  pruned (the state tree's `nvim-managed.list` — a deselected
  language's plugin module leaves with its selection), operator extras
  and the runtime lazy-lock survive. The tree is deliberately not a
  `home.file` surface: the deployed copy is writable, so HM's manifest
  could only refuse a changed managed file, and HM's cleanup only
  deletes its own links. The nixpkgs neovim at
  `.local/bin/nvim` is the domain's `home.file` surface.
- The composed language profile: language capabilities declare profile
  entries as module data (`lazyvim_extras`, `plugin_module`, mason
  packages); one derivation composes them, in declared order, into
  `.config/nvim/lua/languages/profile.lua` (`lib.generators.toLua`; the
  file must `return` the table).
- `EDITOR`/`VISUAL`/`GIT_EDITOR=nvim` as `home.sessionVariables`.
- `.config/nvim/lazy-lock.json`: seeded by the activation merge program
  from the committed baseline (`modules/editor/files/lazy-lock-baseline.json`),
  never byte-compared afterwards (runtime-extended).
- Verify: startup, locks, mason coverage, base/standard/Go behavior.
  Hosts: all.

### `theme`
- The themes (`modules/theme/themes/{dark,light}.nix`) typed by
  `workstation.theme.themes`.
- The consumer registry `workstation.theme.consumers.<name>` (`file`,
  `render`, `reload`); every theme rendered under
  `~/.local/share/workstation/themes/<name>/` with its `tokens.json`.
- The pick: `~/.local/state/workstation/theme/current`, seeded with
  `workstation.theme.default`, moved by `workstation theme <name>`
  (`workstation-theme`).
- Verify: the container E2E (rendered themes, seeded pick, switch, the
  pick across an apply). Hosts: all. [theme](theme.md)

### `terminal`
- `programs.eza` (`ls` = `eza -lh`, `home.shellAliases`).
- The prompt: `programs.starship` + `.config/starship.toml`, a theme
  consumer (`[palettes.workstation]` from the pick's roles; ANSI names with
  `theme` off).
  - Two lines: `[dir][branch][git status]`, then right-aligned
    `[+added-deleted][node][go][elixir][package][exit code][user@host over SSH]`;
    `λ` on the input line, red after a failed command.
  - Runtimes from the mise toolchains on PATH; elixir from `mise current`.
  - ble.sh (bash): loaded before the starship init; a past prompt trims to
    its `λ` line while the directory stays the same.
- mosh: `home.packages` (all legs), `programs.mosh.enable` (NixOS legs); the
  `mosh` wrapper's `--server` sources the remote home-manager session vars
  (`~/.nix-profile/etc/profile.d/hm-session-vars.sh`, the per-user profile's
  on NixOS/darwin: the profile PATH, `LOCALE_ARCHIVE_2_27` for non-C locales)
  and prepends `~/.nix-profile/bin`, `/etc/profiles/per-user/$USER/bin`,
  `/run/current-system/sw/bin` to PATH — an ssh command on a bash host
  sources neither. Other clients (Termius): the same `--server` string.
- btop: `home.packages` (all legs).
- Hosts: all.

### `tmux`
- The `terminal/tmux` member capability: `pkgs.tmux`, the managed `~/.tmux.conf` and its XDG symlink, the tmux2k status plugin as a pinned checkout; `pkgs.tmux` on the system legs.
- The status bar: tmux2k, its options in the managed config, the theme pick's palette over the `onedark` fallback — the theme consumer renders `tmux.conf` into the theme tree, the config sources it.
  - Left: the session alone (`@tmux2k-left-plugins`); directory and git state in the starship prompt.
  - Right: cpu, ram, time; cpu/ram open btop.
  - The running server: every apply and every pick sources `~/.tmux.conf` (the theme consumer's reload).
- The shell drain: the `tmux()` wrapper in bash and zsh — tmux takes the terminal for its own prompt, the wrapper reads the reply and hands the terminal back.
- The server skew: the activate routine `tmuxServerSkew` reports the running server's version against the generation's; a switch never restarts the server (it holds live sessions).
- Verify: `modules/terminal/tmux/verify/tmux.sh` (the binary, the config and its symlink, the plugin checkout, an isolated server parsing the config) and the container E2E (the tmux plane). Hosts: linux/macOS.

## Fresh-host tools

Every tool class ships with the substrate; none stays a documented host
prerequisite. The HOW: the nixpkgs lock carries the versions and
`home.packages` puts the tools on PATH. Inline pin, by exception: the hermes
checkout (the flake input). Every bump moves the owning row and its
consumer together. The hermes manifest (`~/.local/opt/hermes/pin.json`)
keeps its verify lane honest.

## Grain contract

- Domains and capabilities are rollup rows (capability count, file count,
  last applied generation in the header).
- File rows are the drill-down leaves; never a raw file dump at the top.
- Every file appears exactly once, under its primary capability
  (`hd(attribution)`), remaining contributors as an `also` note; entries
  without attribution land in `unattributed`.

## Validation

Fail-closed at eval:

- the machine file: unknown options and wrong types fail the module
  system (the shim validates paths before writing);
- target collisions across capabilities throw;
- envelope identities in the report are asserted unique;
- the identity gate holds personal identity to `hosts/local/`
  (gitignored).

## Lifecycle

| Phase | Owner | Responsibility |
| --- | --- | --- |
| switch / rollback | `workstation apply` / `workstation rollback` | Build the generation from the flake, activate atomically, write the receipt to `switch.log`; the flake is the resolved checkout's committed `HEAD` (`--flake`, `$WORKSTATION_FLAKE`, the enclosing checkout, `$WORKSTATION_CHECKOUT`) with its working-tree machine files; `WORKSTATION_WORKTREE=1` builds the working tree; an explicit `WORKSTATION_SWITCH_FLAKE` wins; `update` pulls the checkout from origin (fast-forward only, as the checkout's user under sudo), then switches; the lock moves with origin's commits; a dirty checkout, local commits origin lacks or a failed pull stop before touching anything |
| system switch | the driver's runner | A `--system` switch runs in a detached nohup process and survives its caller; the caller waits and exits with the switch's code; under sudo the receipts and the routines belong to the invoking user; log: `switch-driver.log` beside `switch.log` |
| `plan` / `status` / `capabilities` / `selected` | `nix eval` over `workstation.report` | Answer the declared state; mutate nothing |
| select | `workstation add <path>...` / `workstation remove <path>...` | Validate against `selectable`, set or drop the flag in `hosts/local/machine.json`, offer the apply (idempotent; the baseline refuses) |
| inquiry | `workstation init` (and `setup`, the full re-ask) | Capture the machine, offer the languages as a checklist pre-filled with the current selection |
| verify lane | the activate routine `verifyHermes` (`modules/agent/verify/hermes.sh`) | The agent stack's consumer smoke against its recorded pins, after every switch |

Reads are pure evals. The container E2E (`tests/nix`) asserts the shape
itself: the switch receipt in `switch.log`, and the home carries only
declared targets.

A switch is the one event a generation carries: the receipt line lands in
`switch.log`, and the theme consumers reload against the live pick
(`~/.local/state/workstation/theme/current`). Consumers read files or watch
the link; nothing polls.

### Lifecycle routines

`nix/modules/routines-home.nix`: `workstation.routines.<event>.<name>`, a
shell body keyed by a camelCase name (`[a-z][a-zA-Z0-9]*`, asserted at
eval), registered by the module owning the state it touches, inside its
capability gate.

- The tree: one per generation (`<event>/<name>`) at the generation's
  root, `workstation-routines` — the home generation's, linked into the
  system generation by `nix/modules/routines-system.nix`; the driver
  carries its own generation's tree as the outgoing one.
- The run: as the invoking user, on every switch (apply, sync, update,
  rollback, either plane).

| Event | Runs | Routines of | A failure |
| --- | --- | --- | --- |
| `teardown` | after the build, before the incoming activation, per name the incoming tree lacks | the outgoing generation | stops the switch before the activation |
| `activate` | after the incoming activation and its receipt | the incoming generation | reports; the switch stands |

- The incoming tree: the built home generation, the built system
  toplevel, or, on a rollback, the previous profile generation — read
  before anything activates.
- Teardown: the undo of a capability's activation state (units, clones,
  copied trees), declared beside its setup hook, idempotent; it fires on
  the switch that drops its name — a deleted capability, a `workstation
  remove`, a rollback across an addition.
- A teardown ships before its capability leaves: only a generation that
  carries it can run it.
- A stopped switch names the teardown and the override:
  `WORKSTATION_SKIP_TEARDOWN=1 workstation <verb>` switches without the
  teardowns.
- An incoming generation without a routine tree runs no teardown.
- Operator data and processes holding sessions stay: a teardown removes
  only what its capability's activation created.

## Payload rule

Host-specific or feature-specific payload stays under the owning
capability as data — no per-capability code hooks, no payload execution:

```text
modules/fonts/files/
modules/languages/node/files/
modules/agent/verify/
```

Anything requiring host execution is a pin derivation, an activation
script, or a verify assertion.

## Verification requirements

- Verify executable versions through the configured environment.
- Verify fonts through host registration or cache visibility.
- Verify Neovim imports by successful startup (and the composed profile).
- Verify languages with real files, parsers, and attached LSP clients.
- Verify formatters by comparing on-disk output.
- Verify the agent capability's full stack on every host, ending in the
  `hermes --version` consumer smoke — an absent or broken runtime is
  provisioning drift, never a documented state.
- Treat directory existence as supporting evidence, not final proof.
