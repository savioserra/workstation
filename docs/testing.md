# Workstation testing

```sh
mise trust && mise install        # once per checkout: the tools of mise.toml
mise run check                    # the source gates
mise run fmt                      # nixfmt over the tracked Nix files
mise run legs                     # every check's and configuration's drvPath
nix flake check                   # the eval gates (tests/nix/checks.nix)
sh tests/nix/run-container.sh     # the container E2E (tests/nix/e2e.nix)
```

## The surface

The test surface is the substrate's own mechanics: the lifecycle, the capability
gating, the pick, the switch driver and its routine registry, the shell wiring
order, the guards. A shipped feature's presence or behavior is the build's
consequence and is never asserted — no "tool X rendered file Y", no
`--version` smokes, no payload-content greps.

Tests run during substrate development. Deployment never verifies: an update
converges state (link, deploy, restart what moved) and runs no smoke, no
registry probe, no consumer boot.

## What each lane proves

| Lane | Proves | Cannot prove |
| --- | --- | --- |
| The check battery | the source gates on any checkout; ShellCheck and nixfmt from the flake's lock where nix answers | that anything evaluates or activates |
| The eval gates | every leg's toplevel and home configuration evaluates — the system plane's only gate | an activation; no VM runs |
| The container E2E | a bare home, one apply from the flake, the substrate's own surface end to end — the fresh-host parity proof | systemd's view of user units, user-plane separation (a single-user image, no service manager); native macOS arm64 or WSL; a shipped tool's behavior |
| The switch driver check | the real driver over a scratch checkout and a stubbed nix (`tests/nix/switch-driver.sh`) | a real activation |

- A nix build cannot drive docker: `checks.<system>.container-e2e` stages the lane's entry; the run is that entry on a docker host.
- The container E2E builds `git archive HEAD`: uncommitted edits are not under test.
- Without a usable docker the lane refuses, naming the reason — never a degraded run.

## Isolation

- Never run fixtures against an applied home: a scratch context only, never a live home or the operator's store paths.
- Failures keep the build log, the container log and the failing exit code.
- No downloaded lint tools to close a local gap.
