# Tool sourcing

Platforms: linux x86_64 (WSL counts as linux), macOS arm64.

## Sourcing law

- One nixpkgs input (`nixos-unstable`); `flake.lock` is the version surface.
- An inline pin only where nixpkgs lacks coverage, declared in the owning module beside its consumer — one pin, one owner; a bump moves the pin, its hash and the consumer together.
- No unpinned downloads, no `sudo`, no OS package manager for a managed tool.

## Reading the versions

| Question | Command |
| --- | --- |
| A nixpkgs tool | `nix eval --raw --inputs-from . nixpkgs#<tool>.version` |
| The inline pins | `git grep -n fetchFromGitHub modules` |
| The language toolchains | `cat ~/.config/mise/config.toml` — the enabled members' pins |

## Moving the versions

```sh
nix flake update && git commit flake.lock && git push   # the lock moves on origin
workstation update                                      # each host follows
```

## Host prerequisites

- nix with flakes — the one prerequisite: host-owned on standalone home-manager hosts, platform-managed on NixOS and nix-darwin; `install.sh` ensures it.
- Every tool a capability names ships with the substrate.

## Outside the substrate

| Tool | Why | Owner |
| --- | --- | --- |
| Git on Linux | distro-provided | the distro; nix hosts carry it in the host configuration |
| C compiler and build tools, Linux fontconfig, macOS CLT | build and font-verification prerequisites | the user or the CI image |
| 1Password desktop app and session | interactive authentication | the official app ([secrets](secrets.md)) |
| Mason tools, lazy.nvim plugins | Neovim-internal | their lockfiles ([nvim](nvim.md)) |
