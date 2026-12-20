# The tmux pubsub app's derivations: the workspace, the adapter and the render
# bundles, its typecheck.
{ pkgs }:
let
  npmDepsHash = "sha256-s4uXHqrKcsbb7pDx/LCv9y9KKtbHLA73BpzmXeZJHwA=";

  # the sources with the lockfile's dependencies installed beside them
  workspace = pkgs.buildNpmPackage {
    pname = "workstation-tmux-pubsub-workspace";
    version = "1.0.0";
    src = ./app;
    inherit npmDepsHash;
    # the bus's own socket discovery and claim, from the pubsub app's source:
    # the adapter binds its socket by the same rules, and the bundle, the
    # typecheck and the tests all read this one file
    postPatch = ''
      cp ${../../pubsub/app/src/socket.ts} src/pubsub-socket.ts
      chmod u+w src/pubsub-socket.ts
    '';
    buildPhase = ''
      runHook preBuild
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      mkdir -p $out
      cp -r . $out
      runHook postInstall
    '';
  };

  # one ESM file, node at runtime, tmux on the path
  bundle =
    name: entry:
    pkgs.runCommand "workstation-tmux-${name}"
      {
        nativeBuildInputs = [
          pkgs.esbuild
          pkgs.makeWrapper
        ];
      }
      ''
        mkdir -p $out/lib/tmux $out/bin
        esbuild ${workspace}/src/${entry} \
          --bundle --platform=node --format=esm --target=node24 \
          --outfile=$out/lib/tmux/${entry}.js
        makeWrapper ${pkgs.nodejs}/bin/node $out/bin/workstation-tmux-${name} \
          --add-flags $out/lib/tmux/${entry}.js \
          --set WORKSTATION_TMUX_ADAPTER $out/bin/workstation-tmux-${name} \
          --prefix PATH : ${pkgs.tmux}/bin:${pkgs.coreutils}/bin
      '';
in
{
  inherit workspace;

  adapter = bundle "adapter" "adapter.ts";
  render = bundle "render" "render.ts";

  typecheck =
    pkgs.runCommand "workstation-tmux-pubsub-typecheck" { nativeBuildInputs = [ pkgs.nodejs ]; }
      ''
        cd ${workspace}
        node node_modules/typescript/bin/tsc --noEmit -p tsconfig.json
        touch $out
      '';

  tests =
    pkgs.runCommand "workstation-tmux-pubsub-tests"
      {
        nativeBuildInputs = [
          pkgs.esbuild
          pkgs.nodejs
          # a case drives a server of its own, never the host's
          pkgs.tmux
        ];
      }
      ''
        for entry in records collectors; do
          esbuild ${workspace}/test/$entry.test.ts \
            --bundle --platform=node --format=esm --target=node24 \
            --outfile=$entry.mjs
        done
        # a case that never settles fails the lane instead of hanging the build
        node --test --test-timeout=60000 ./*.mjs
        touch $out
      '';
}
