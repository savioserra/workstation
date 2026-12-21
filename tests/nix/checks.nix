# The flake's check surface: leg eval gates, the e2e persona homes and
# driver, the staged container lane. The legs come from nix/flake/legs.nix;
# nothing here declares machine state.
{
  self,
  pkgs,
  home,
  legs,
  report,
}:
let
  inherit (pkgs) lib;
  e2eHome =
    selections:
    (home pkgs.stdenv.hostPlatform.system [
      ./e2e-home.nix
      selections
    ]).activationPackage;

  evalCheck =
    name: drvPath:
    pkgs.runCommand "workstation-check-${name}"
      {
        drv = builtins.unsafeDiscardStringContext drvPath;
      }
      ''
        mkdir -p "$out"
        printf '%s\n' "$drv" > "$out/drv"
      '';
in
{
  report-reads = pkgs.runCommand "workstation-check-report-reads" {
    report = builtins.toJSON report;
    passAsFile = [ "report" ];
  } ''mkdir -p "$out" && mv "$reportPath" "$out/report.json"'';

  linux-leg-eval = evalCheck "linux-leg-eval" legs.linux.config.system.build.toplevel.drvPath;
  wsl-leg-eval = evalCheck "wsl-leg-eval" legs.wsl.config.system.build.toplevel.drvPath;
  mac-leg-eval = evalCheck "mac-leg-eval" legs.mac.config.system.build.toplevel.drvPath;
  home-legs-eval = evalCheck "home-legs-eval" legs.home.activationPackage.drvPath;

  # the control: the NixOS leg's terminal carries the system's mosh-server
  # integration
  linux-terminal-mosh-eval =
    let
      moshRange = {
        from = 60000;
        to = 61000;
      };
      inherit (legs.linux) config;
    in
    assert lib.assertMsg config.programs.mosh.enable
      "linux-terminal-mosh-eval: programs.mosh.enable is off on the NixOS leg";
    assert lib.assertMsg (lib.elem moshRange config.networking.firewall.allowedUDPPortRanges)
      "linux-terminal-mosh-eval: the mosh UDP range is not open on the NixOS leg";
    evalCheck "linux-terminal-mosh-eval" config.system.build.toplevel.drvPath;

  # the terminal off on the operator home: the NixOS leg keeps no mosh-server
  # integration behind it
  linux-minus-terminal-eval =
    let
      leg = legs.linux.extendModules {
        modules = [
          (
            { config, ... }:
            {
              home-manager.users.${config.workstation.host.user}.workstation.terminal.enable = false;
            }
          )
        ];
      };
    in
    assert lib.assertMsg (
      !leg.config.programs.mosh.enable
    ) "linux-minus-terminal-eval: programs.mosh.enable holds with the operator home's terminal off";
    assert lib.assertMsg (
      !lib.any (range: range.from == 60000) leg.config.networking.firewall.allowedUDPPortRanges
    ) "linux-minus-terminal-eval: the mosh UDP range stays open with the operator home's terminal off";
    assert lib.assertMsg (!(leg.config.security.wrappers ? utempter))
      "linux-minus-terminal-eval: the utempter wrapper stays declared with the operator home's terminal off";
    evalCheck "linux-minus-terminal-eval" leg.config.system.build.toplevel.drvPath;

  # the theme domain off: a consumer guards its theme contribution, so the
  # home leg still evaluates without the tokens
  home-minus-theme-eval =
    evalCheck "home-minus-theme-eval"
      (home pkgs.stdenv.hostPlatform.system [
        ./e2e-home.nix
        { workstation.theme.enable = false; }
      ]).activationPackage.drvPath;

  # a theme set carrying neither shipped theme: the database domain injects
  # one textual theme per workstation theme, so the consumer's pick names an
  # injected theme and the patched harlequin still evaluates
  database-custom-themes-eval =
    let
      customHome = home pkgs.stdenv.hostPlatform.system [
        ./e2e-home.nix
        {
          workstation.theme.themes = lib.mkForce {
            ocean = {
              appearance = "dark";
              palette = {
                accent = "#2bb0c4";
                ok = "#3fbf7f";
                warn = "#d8a53c";
                err = "#d2524f";
                chrome = "#1d3a4a";
                text = "#e7f2f5";
                shortcut = "#7aa2f7";
                selected_bg = "#2bb0c4";
                selected_fg = "#04141c";
                inactive = "#5f7d8c";
                ramp_start = "#3fbf7f";
                ramp_mid = "#d8a53c";
                ramp_end = "#d2524f";
                bg = "#04141c";
                muted = "#5f7d8c";
              };
            };
          };
          workstation.theme.default = "ocean";
        }
      ];
      defaultHome = home pkgs.stdenv.hostPlatform.system [ ./e2e-home.nix ];
      picked =
        homeConfig: theme:
        homeConfig.config.workstation.theme.consumers.harlequin.render
          homeConfig.config.workstation.theme.tokens.${theme};
      harlequin = lib.findFirst (p: (p.pname or "") == "harlequin") null (
        customHome.config.home.packages
      );
      names = lib.attrNames customHome.config.workstation.theme.themes;
    in
    assert lib.assertMsg (names == [ "ocean" ])
      "database-custom-themes-eval: the custom home carries the themes ${lib.concatStringsSep ", " names}";
    assert lib.assertMsg (lib.hasInfix ''theme = "starlight-ocean"'' (picked customHome "ocean"))
      "database-custom-themes-eval: the harlequin consumer does not pick starlight-ocean (${picked customHome "ocean"})";
    assert lib.assertMsg (
      harlequin != null
    ) "database-custom-themes-eval: the custom home's packages carry no harlequin";
    assert lib.assertMsg (lib.hasPrefix builtins.storeDir harlequin.drvPath)
      "database-custom-themes-eval: the patched harlequin does not evaluate";
    assert lib.assertMsg (lib.hasInfix ''theme = "starlight-dark"'' (picked defaultHome "dark"))
      "database-custom-themes-eval: the shipped dark theme does not pick starlight-dark (${picked defaultHome "dark"})";
    assert lib.assertMsg (lib.hasInfix ''theme = "starlight-light"'' (picked defaultHome "light"))
      "database-custom-themes-eval: the shipped light theme does not pick starlight-light (${picked defaultHome "light"})";
    evalCheck "database-custom-themes-eval" customHome.activationPackage.drvPath;

  # a teardown under a domain-level owner: the registry refuses an unkeyed
  # one, read from the failing assertions, and holds for a member-level owner
  # or a key
  teardown-keys-eval =
    let
      probeHome =
        probe:
        home pkgs.stdenv.hostPlatform.system (
          [
            ./e2e-home.nix
            ./assertions-held.nix
          ]
          ++ lib.optional (probe != null) { workstation.routines.teardown.probe = probe; }
        );
      failures =
        homeConfig:
        map (entry: entry.message) (
          lib.filter (entry: !entry.assertion) (lib.concatLists homeConfig.options.assertions.definitions)
        );
      refusals =
        homeConfig:
        lib.filter (message: lib.hasInfix "a teardown under a domain-level owner carries a key" message) (
          failures homeConfig
        );
      unkeyed = probeHome {
        owner = "agent";
        body = "true";
      };
      member = probeHome {
        owner = "agent/memory";
        body = "true";
      };
      keyed = probeHome {
        owner = "agent";
        key = "probe";
        body = "true";
      };
      routineFailures = lib.filter (lib.hasPrefix "workstation.routines:") (failures (probeHome null));
    in
    assert lib.assertMsg (lib.any (lib.hasInfix "teardown.probe (owner agent)") (refusals unkeyed))
      "teardown-keys-eval: an unkeyed teardown owned by a domain reaches the failing assertions ${lib.concatStringsSep " | " (failures unkeyed)}";
    assert lib.assertMsg (refusals member == [ ])
      "teardown-keys-eval: a member-level owner is refused the key (${lib.concatStringsSep " | " (refusals member)})";
    assert lib.assertMsg (refusals keyed == [ ])
      "teardown-keys-eval: a keyed domain-level owner is refused (${lib.concatStringsSep " | " (refusals keyed)})";
    assert lib.assertMsg (routineFailures == [ ])
      "teardown-keys-eval: the e2e home's own routines fail (${lib.concatStringsSep " | " routineFailures})";
    evalCheck "teardown-keys-eval" keyed.activationPackage.drvPath;

  # the retention bounds: the options refuse a negative window or ring, and
  # take the 0 that disables either one
  pubsub-bounds-eval =
    let
      bounded =
        selection:
        (home pkgs.stdenv.hostPlatform.system [
          ./e2e-home.nix
          selection
        ]).config.workstation.pubsub;
      refuses =
        option: !(builtins.tryEval (bounded { workstation.pubsub.${option} = -1; }).${option}).success;
      disabled = bounded {
        workstation.pubsub.historyDays = 0;
        workstation.pubsub.memoryEvents = 0;
      };
    in
    assert lib.assertMsg (refuses "historyDays")
      "pubsub-bounds-eval: workstation.pubsub.historyDays takes -1";
    assert lib.assertMsg (refuses "memoryEvents")
      "pubsub-bounds-eval: workstation.pubsub.memoryEvents takes -1";
    assert lib.assertMsg (disabled.historyDays == 0 && disabled.memoryEvents == 0)
      "pubsub-bounds-eval: 0 does not reach the bus (historyDays ${toString disabled.historyDays}, memoryEvents ${toString disabled.memoryEvents})";
    evalCheck "pubsub-bounds-eval"
      (home pkgs.stdenv.hostPlatform.system [
        ./e2e-home.nix
        {
          workstation.pubsub.historyDays = 0;
          workstation.pubsub.memoryEvents = 0;
        }
      ]).activationPackage.drvPath;
  # pubsub parity on darwin: the bus, every consumer and the tmux adapter are
  # launchd agents sharing the state home's socket
  darwin-pubsub-eval =
    let
      darwinHome = home "aarch64-darwin" [ ./e2e-home.nix ];
      cfg = darwinHome.config;
      stateHome = cfg.xdg.stateHome;
      socket = "${stateHome}/workstation/pubsub.sock";
      agents = cfg.launchd.agents;
      bus = agents.workstation-pubsub.config;
      adapter = agents.workstation-tmux-adapter.config;
      consumers = cfg.workstation.pubsub.consumers;
      consumerNames = lib.attrNames consumers;
      consumerAgent = name: agents."workstation-pubsub-${name}".config;
      carries =
        args: flag: value:
        lib.elem flag args && lib.elem value args;
    in
    assert lib.assertMsg cfg.workstation.pubsub.enable
      "darwin-pubsub-eval: workstation.pubsub is off on a darwin home";
    assert lib.assertMsg (cfg.workstation.pubsub.socketPath == socket)
      "darwin-pubsub-eval: the pubsub socket path is ${toString cfg.workstation.pubsub.socketPath}, not ${socket}";
    assert lib.assertMsg
      (
        bus.ProgramArguments == [
          "${cfg.workstation.pubsub.program}/bin/workstation-pubsub"
          "run"
          "--socket"
          socket
          "--state"
          "${stateHome}/workstation/pubsub"
          "--history-days"
          "1"
          "--memory"
          "512"
        ]
      )
      "darwin-pubsub-eval: the bus agent's argv does not carry the explicit socket and state (${builtins.concatStringsSep " " bus.ProgramArguments})";
    assert lib.assertMsg (
      bus.KeepAlive == true && bus.RunAtLoad == true
    ) "darwin-pubsub-eval: the bus agent is not kept alive and started at load";
    assert lib.assertMsg (lib.elem "tmuxTheme" consumerNames)
      "darwin-pubsub-eval: the tmux theme consumer is not declared (${lib.concatStringsSep ", " consumerNames})";
    assert lib.assertMsg (lib.all (
      name: carries (consumerAgent name).ProgramArguments "--socket" socket
    ) consumerNames) "darwin-pubsub-eval: a pubsub consumer agent does not carry the explicit socket";
    assert lib.assertMsg (
      carries adapter.ProgramArguments "--bus" socket
      && carries adapter.ProgramArguments "--own" "${stateHome}/workstation/tmux-adapter.sock"
    ) "darwin-pubsub-eval: the tmux adapter agent does not carry the explicit bus and own socket";
    evalCheck "darwin-pubsub-eval" darwinHome.activationPackage.drvPath;
  e2e-home = e2eHome ./e2e-selections.nix;
  e2e-minus-go-home = e2eHome ./e2e-selections-minus-go.nix;
  e2e-driver = pkgs.callPackage ./e2e.nix {
    inherit self;
  };

  # the pubsub app: its typecheck and its tests, built by the check itself
  pubsub =
    let
      pkg = import ../../modules/pubsub/package.nix { inherit pkgs; };
    in
    pkgs.runCommand "workstation-check-pubsub" { } ''
      mkdir -p "$out"
      ln -s ${pkg.app} "$out/app"
      ln -s ${pkg.typecheck} "$out/typecheck"
      ln -s ${pkg.tests} "$out/tests"
    '';

  # the tmux app: its adapter, its render consumer and its typecheck
  tmux-pubsub =
    let
      pkg = import ../../modules/terminal/tmux/package.nix { inherit pkgs; };
    in
    pkgs.runCommand "workstation-check-tmux-pubsub" { } ''
      mkdir -p "$out"
      ln -s ${pkg.adapter} "$out/adapter"
      ln -s ${pkg.render} "$out/render"
      ln -s ${pkg.typecheck} "$out/typecheck"
      ln -s ${pkg.tests} "$out/tests"
    '';

  switch-driver =
    let
      # the outgoing routine tree both gate drivers carry: each routine
      # logs beside the gate's home; `broken` fails; the manifest gives
      # each teardown its owner and key (tests/nix/switch-driver.sh writes
      # the incoming one per case)
      probe =
        name:
        pkgs.writeShellScript "workstation-check-routine-${name}" ''
          echo "ROUTINE: ${name}" >>"$HOME/../log"
        '';
      routines = pkgs.runCommand "workstation-check-switch-driver-routines" { } ''
        mkdir -p $out/teardown $out/activate
        ln -s ${probe "activate-outgoing"} $out/activate/probe
        ln -s ${probe "teardown-gone"} $out/teardown/gone
        ln -s ${probe "teardown-kept"} $out/teardown/kept
        ln -s ${probe "teardown-renamed"} $out/teardown/renamed
        ln -s ${probe "teardown-served"} $out/teardown/served
        ln -s ${pkgs.writeShellScript "workstation-check-routine-broken" "exit 1"} $out/teardown/broken
        cp ${manifest} $out/manifest.json
      '';
      manifest = pkgs.writeText "workstation-check-switch-driver-manifest.json" (
        builtins.toJSON {
          on = [
            "gone"
            "kept"
            "fragile"
            "net"
          ];
          teardown = {
            gone = {
              owner = "gone";
              key = null;
            };
            kept = {
              owner = "kept";
              key = null;
            };
            renamed = {
              owner = "kept";
              key = null;
            };
            served = {
              owner = "net";
              key = "serve /a http://a";
            };
            broken = {
              owner = "fragile";
              key = "k";
            };
          };
        }
      );
      driver =
        homeAttr:
        import ../../nix/lib/switch.nix {
          inherit (pkgs) lib;
          inherit pkgs homeAttr routines;
          systemAttr = "sys";
        };
    in
    pkgs.runCommand "workstation-check-switch-driver"
      {
        nativeBuildInputs = [
          # the gate takes the switch lock itself to stand in for a holder
          pkgs.flock
          pkgs.git
          pkgs.jq
        ];
      }
      ''
        bash ${./switch-driver.sh} \
          ${driver null}/bin/workstation-switch \
          ${driver "old@key"}/bin/workstation-switch
        mkdir -p "$out"
      '';

  # the agent teardown: teardown_due read from the driver over the agent
  # home's own routine tree, and the uninstall's checkout guard
  # (tests/nix/hermes-teardown.sh)
  hermes-teardown =
    let
      agentHome = home pkgs.stdenv.hostPlatform.system [
        ./e2e-home.nix
        { workstation.agent.enable = true; }
      ];
      routines = agentHome.config.workstation.switch.routines;
      driver = import ../../nix/lib/switch.nix {
        inherit (pkgs) lib;
        inherit pkgs routines;
      };
    in
    pkgs.runCommand "workstation-check-hermes-teardown"
      {
        nativeBuildInputs = [
          pkgs.git
          pkgs.jq
        ];
      }
      ''
        bash ${./hermes-teardown.sh} \
          ${driver}/bin/workstation-switch \
          ${../../modules/agent/files/hermes-uninstall.sh}
        mkdir -p "$out"
      '';

  # the tailscaled guards: the real ensure script over a scratch root, a
  # stubbed service manager and the generated activation
  # (tests/nix/tailscaled-ensure.sh); the gate's PATH answers every host
  # tool, so the wrapper carries the prelude alone
  tailscaled-ensure =
    let
      ensure = (import ../../nix/lib/payload.nix { inherit lib pkgs; }).script {
        name = "workstation-tailscaled";
        prelude = "TAILSCALE_PKG=${pkgs.tailscale}\n";
        file = ../../modules/network/files/tailscaled-ensure.sh;
      };
      activation =
        pkgs.writeText "workstation-check-tailscaled-activation"
          (home pkgs.stdenv.hostPlatform.system [
            ./e2e-home.nix
            ./e2e-selections.nix
          ]).config.home.activation.ensure-tailscaled.data;
    in
    pkgs.runCommand "workstation-check-tailscaled-ensure"
      {
        nativeBuildInputs = [
          pkgs.coreutils
          pkgs.diffutils
          pkgs.gnugrep
        ];
      }
      ''
        bash ${./tailscaled-ensure.sh} ${ensure}/bin/workstation-tailscaled ${activation}
        mkdir -p "$out"
      '';

  # the terminal's OSC passthrough: the real payload with the module's own
  # inputs, over a scratch home and a pseudo-terminal
  # (tests/nix/terminal-colors.sh) — nothing stubbed
  terminal-colors =
    let
      colors = (import ../../nix/lib/payload.nix { inherit lib pkgs; }).script {
        name = "workstation-terminal-colors";
        inputs = [
          pkgs.coreutils
          pkgs.gnused
          pkgs.tmux
        ];
        file = ../../modules/terminal/files/workstation-terminal-colors.sh;
      };
    in
    pkgs.runCommand "workstation-check-terminal-colors"
      {
        nativeBuildInputs = [
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.gnused
          # the pty the payload needs to paint at all
          pkgs.util-linux
        ];
      }
      ''
        bash ${./terminal-colors.sh} ${colors}/bin/workstation-terminal-colors
        mkdir -p "$out"
      '';

  # the nvim deploy: the generated activation over a scratch home — the
  # managed set lands writable, the operator's own paths keep their modes
  # (tests/nix/nvim-deploy.sh)
  nvim-deploy =
    let
      activation =
        pkgs.writeText "workstation-check-nvim-deploy-activation"
          (home pkgs.stdenv.hostPlatform.system [
            ./e2e-home.nix
          ]).config.home.activation.deploy-nvim-config.data;
    in
    pkgs.runCommand "workstation-check-nvim-deploy"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.coreutils
          pkgs.diffutils
          pkgs.findutils
        ];
      }
      ''
        bash ${./nvim-deploy.sh} ${activation}
        mkdir -p "$out"
      '';

  lazy-lock-merge =
    pkgs.runCommand "workstation-check-lazy-lock-merge"
      {
        nativeBuildInputs = [
          pkgs.bash
          pkgs.coreutils
          pkgs.diffutils
          pkgs.gnugrep
          pkgs.jq
        ];
      }
      ''
        bash ${./lazy-lock-merge.sh} ${../../modules/editor/files/lazy-lock-merge.sh} ${../../modules/editor/files/lazy-lock-baseline.json}
        mkdir -p "$out"
      '';

  # the shipped dark theme derived from the vendored OpenCode Classic
  # document: the roles the document resolves to, the consumer files they
  # render, the token a changed role reads, and the refusal of a reference
  # that resolves nowhere
  theme-classic-eval =
    let
      doc = lib.importJSON ../../modules/theme/files/opencode-classic.json;
      paletteOf = document: import ../../modules/theme/classic.nix document { mode = "dark"; };
      darkHome = home pkgs.stdenv.hostPlatform.system [ ./e2e-home.nix ];
      tokens = darkHome.config.workstation.theme.tokens.dark;

      roles = {
        accent = "#fab283";
        ok = "#7fd88f";
        warn = "#f5a742";
        err = "#e06c75";
        chrome = "#484848";
        text = "#eeeeee";
        shortcut = "#9d7cd8";
        selected_bg = "#fab283";
        selected_fg = "#0a0a0a";
        inactive = "#808080";
        ramp_start = "#7fd88f";
        ramp_mid = "#f5a742";
        ramp_end = "#e06c75";
        bg = "#0a0a0a";
        muted = "#808080";
      };
      # each consumer's dark render by sha256: the rendered bytes, not the
      # roles alone (`nix eval` the render to read one back)
      renders = {
        opencode = "572a0d341be2782791387a0d67afa8b4079360396b879331bdc7a9e1756301eb";
        harlequin = "078817da064e7bafef94780a6c752f495cb5867752c4fa125f06f12529985e68";
        terminalColors = "a78bd138ca68909fd9aeec08f4b438763a66182e76c0cd127e0762deaa32de54";
      };
      rendered = lib.mapAttrs (
        name: _:
        builtins.hashString "sha256" (darkHome.config.workstation.theme.consumers.${name}.render tokens)
      ) renders;

      # a UI token moved: the role that reads it follows
      drifted = paletteOf (
        doc
        // {
          base = lib.recursiveUpdate doc.base { text.feedback.warning.base = "#123456"; };
        }
      );
      # a hue moved: only the roles that hop through it follow
      hopped = paletteOf (
        doc
        // {
          dark = lib.recursiveUpdate doc.dark { hue.gray."200" = "#abcdef"; };
        }
      );
      dangling = paletteOf (lib.recursiveUpdate doc { base.text.base = "$hue.nope.200"; });
    in
    assert lib.assertMsg (
      tokens.palette == roles
    ) "theme-classic-eval: the dark roles read ${builtins.toJSON tokens.palette}";
    assert lib.assertMsg (
      rendered == renders
    ) "theme-classic-eval: the dark consumer renders hash ${builtins.toJSON rendered}";
    assert lib.assertMsg (
      drifted.warn == "#123456"
    ) "theme-classic-eval: a moved text.feedback.warning.base leaves warn ${drifted.warn}";
    assert lib.assertMsg (
      hopped.text == "#abcdef"
    ) "theme-classic-eval: a moved hue.gray.200 leaves text ${hopped.text}";
    assert lib.assertMsg (removeAttrs hopped [ "text" ] == removeAttrs roles [ "text" ])
      "theme-classic-eval: a moved hue.gray.200 reaches ${
        builtins.toJSON (removeAttrs hopped [ "text" ])
      }";
    assert lib.assertMsg (
      !(builtins.tryEval dangling.text).success
    ) "theme-classic-eval: text.base resolves through a hue the document lacks";
    evalCheck "theme-classic-eval" darkHome.activationPackage.drvPath;

  container-e2e =
    pkgs.runCommand "workstation-check-container-e2e"
      {
        src = self;
        script = ./run-container.sh;
      }
      ''
        mkdir -p "$out/bin" "$out/share"
        install -m 0755 "$script" "$out/bin/run-container-e2e"
        printf '%s\n' "$src" > "$out/share/flake-src"
        sh -n "$out/bin/run-container-e2e"
      '';
}
