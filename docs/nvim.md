# Neovim reference

LazyVim on lazy.nvim, deployed to `~/.config/nvim` from
`modules/editor/nvim/files/.config/nvim/` by the editor domain's
activation.

## Laws

- The deployed tree is runtime configuration only: a language capability declares its profile entry (`workstation.editor.languages.<id>`, typed in `modules/editor/editor-config.nix`) and ships its spec file; deployed Neovim never imports a capability module.
- Mode-specific behavior (the headless sync) stays in `lua/config/sync.lua` and `lua/plugins/mason.lua`; normal editor specs import no capability-runtime module.
- `lazy-lock.json` is runtime-extended state, never byte-owned: the substrate's pins win, plugins the host installed stay (`modules/editor/files/lazy-lock-merge.sh`).
- A project on a formatter other than the substrate's (`lua/config/options.lua`) owns that choice in its project-root `.lazy.lua`, never in the substrate.
- The colors follow the theme pick's appearance only ([theme](theme.md)).

## Restoring the locks

- Every switch: all three, headless (`nvimSync` activate routine, `modules/editor/editor-sync.nix`)
- By hand:

| State | File | Restore |
| --- | --- | --- |
| Plugins | `lazy-lock.json` | `:Lazy restore` |
| Mason tools | `mason-lock.json` | `:MasonLockRestore` |
| Tree-sitter parsers | the parser config + its locked plugin | `:TSUpdate` |
