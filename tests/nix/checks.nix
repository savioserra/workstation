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

  # the theme domain off: a consumer guards its theme contribution, so the
  # home leg still evaluates without the tokens
  home-minus-theme-eval =
    evalCheck "home-minus-theme-eval"
      (home pkgs.stdenv.hostPlatform.system [
        ./e2e-home.nix
        { workstation.theme.enable = false; }
      ]).activationPackage.drvPath;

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

  # the agent teardown against the real driver's teardown_due and the
  # uninstall's checkout guard (tests/nix/hermes-teardown.sh): the
  # outgoing manifest's agent teardowns are the agent home's own
  hermes-teardown =
    let
      inherit (pkgs) lib;
      agentHome = home pkgs.stdenv.hostPlatform.system [
        ./e2e-home.nix
        { workstation.agent.enable = true; }
      ];
      manifest = pkgs.writeText "workstation-check-hermes-teardown-manifest.json" (
        builtins.toJSON {
          on = [ "agent" ];
          teardown = lib.mapAttrs (_: t: { inherit (t) owner key; }) (
            lib.filterAttrs (_: t: t.owner == "agent") agentHome.config.workstation.routines.teardown
          );
        }
      );
      routines = pkgs.runCommand "workstation-check-hermes-teardown-routines" { } ''
        mkdir -p $out/teardown
        cp ${manifest} $out/manifest.json
      '';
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
