# Repository reference

## Where to read

| Path | Role |
| --- | --- |
| `README.md` | Install and daily use |
| `AGENTS.md` | The contributor contract |
| `bin/workstation` | The launcher: flake resolution, verb dispatch (`workstation help`) |
| `flake.nix`, `nix/flake/` | The flake: systems, machine files, plane hubs, legs, outputs, checks |
| `nix/report.nix` | The read verbs |
| `nix/lib/` | The shared libraries: the machine file, the module helpers, the switch driver |
| `nix/modules/` | The plane cores, the routine registry |
| `modules/` | The capability domains, module and payload co-located (`modules/default.nix` lists them) |
| `hosts/` | The system legs, the machine-file template; `local/` the machine's own copy (gitignored) |
| `tests/nix/` | The container E2E, the switch-driver check, the check wiring |
| `.github/` | The check battery, CI, release archives |

## Documents

| Document | Carries |
| --- | --- |
| [architecture.md](architecture.md) | The invariants, the client law |
| [capabilities.md](capabilities.md) | The selection, declaration and lifecycle contracts |
| [home-state.md](home-state.md) | Home state law |
| [testing.md](testing.md) | The lanes: what each proves and cannot |
| [tools.md](tools.md) | Tool sourcing, reading and moving the versions, prerequisites |
| [secrets.md](secrets.md) | The 1Password boundary, operator setup |
| [nvim.md](nvim.md) | The editor laws, the lock restores |
| [theme.md](theme.md) | The pick, the consumer laws |
| [tmux.md](tmux.md) | The multiplexer's external constraints |
