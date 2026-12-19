# Orca fleet: operational lessons

Traps from landing `agent/orca` and `workstation join`.

- **Serve runtime is Electron, everywhere.** `orcad` serve refuses a desktop
  window on the same profile ("another orcad owns the data root") and
  autoupdates remotely (breaks the pin). `ORCA_SERVE_RUNTIME=electron` makes
  the app's own process the server: windows open from it, remote updates
  report `manual-service-update-required`.
- **Root hosts need `ORCA_ELECTRON_NO_SANDBOX=1`**; Electron refuses
  sandbox-less root with SIGTRAP. Same for hosts under AppArmor's
  `apparmor_restrict_unprivileged_userns=1`. The store build drops
  `chrome-sandbox` (setuid impossible), so non-root hosts rely on
  unprivileged user namespaces.
- **Never `--supervise` under a service manager.** Orca's supervisor latches
  after 6 failures in 15 minutes and refuses to start until a login starts
  it. Plain `serve` + systemd `Restart=always` / launchd `KeepAlive` instead.
  The brake state is `~/.config/orca/serve-supervisor-brake.json`.
- **Patch only the app's own binaries with autoPatchelf**; the
  `orcad-template` tree is checksum-gated and stages servers onto other
  hosts — a patched binary fails the hash check and the orcad slot won't
  prepare.
- **`serve` writes CLI dispatcher links into `~/.local/bin`** on every start.
  Profile-bin-first PATH keeps the substrate's `orca` winning; the teardown
  removes links that point into a store copy.
- **Display:** a graphical session restart (`orca-server-display`, PartOf
  graphical-session.target) puts the server on the session's display; without
  a session it runs headless under Xvfb (PATH-appended last so terminals
  inherit the operator's PATH first).
- **Pairing is local-user only**: `orca pair --json` mints a code on the
  running server; `orca environment add --name <n> --pairing-code <c>` saves
  it. `workstation join` brokers every two hosts over ssh.
- **ssh async-list stdin**: a backgrounded `ssh` gets `/dev/null` on stdin by
  POSIX, so the remote script must ride a saved fd (`{ ssh ... <&3 & } 3<&0`).
  Any watchdog subshell must not inherit the caller's pipes or it holds them
  open past its kill.
- **Host-side shadows:** omarchy's `/etc/mise/conf.d/omarchy-tools.toml` pins
  `opencode latest`, and mise shims precede the profile bin — the substrate's
  pinned opencode is shadowed on such hosts until the pin moves.
