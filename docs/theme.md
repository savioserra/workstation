# Theme capability

One palette for every surface that renders color, picked at run time.
Owned by `modules/theme/`.

```bash
workstation theme              # the current pick
workstation theme list         # every theme, the pick starred
workstation theme <name>       # pick: applied at once, kept across applies
workstation theme toggle       # the other appearance (the tmux bar's switch)
```

## Laws

- Roles are the API, values are data: a consumer references role names, never a literal color.
- The pick is runtime state, outside the generation: `~/.local/state/workstation/theme/current`; an apply keeps a live pick and seeds `workstation.theme.default` only when none exists.
- A consumer reads through the pick's link, or subscribes to the bus's `theme.changed` and re-reads; nothing polls.
- The terminal is a consumer: every local shell paints it with the pick's background and foreground (OSC sequences), and a pick repaints it at once.
- A machine overrides one role or adds a theme in its settings (`settings.workstation.theme.themes.<name>…`); presets merge per leaf.

## Following the pick

- The registry: `workstation.theme.consumers.<name>`, declared in `modules/theme/theme.nix`; a domain registers from its own module, guarded by `ws.whenOn "theme"`, and owns its render.
- A consumer that must re-read a pick subscribes to `theme.changed` through `workstation.pubsub.consumers`, guarded by `ws.whenOn "theme"` and `ws.whenOn "pubsub"`; the handler reads one envelope from stdin.
- The registered consumers: `git grep -n 'consumers\.' modules`.
- A setup that maps every theme at eval (skins, generated files) reads `ws.themeTokens`.
