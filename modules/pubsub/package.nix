# The pubsub app's derivations: the workspace, the bundle, its typecheck and
# its tests.
{ pkgs }:
let
  npmDepsHash = "sha256-Ba1/I2LtS1cRqmS3KPXYHc/e+JQhTHB1nUMqvwrpZbw=";

  # the sources with the lockfile's dependencies installed beside them
  workspace = pkgs.buildNpmPackage {
    pname = "workstation-pubsub-workspace";
    version = "1.0.0";
    src = ./app;
    inherit npmDepsHash;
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
  # one ESM file, node at runtime
  app =
    pkgs.runCommand "workstation-pubsub"
      {
        nativeBuildInputs = [
          pkgs.esbuild
          pkgs.makeWrapper
        ];
      }
      ''
        mkdir -p $out/lib/pubsub $out/bin
        esbuild ${workspace}/src/main.ts \
          --bundle --platform=node --format=esm --target=node24 \
          --outfile=$out/lib/pubsub/main.js
        makeWrapper ${pkgs.nodejs}/bin/node $out/bin/workstation-pubsub \
          --add-flags $out/lib/pubsub/main.js
      '';
in
{
  inherit workspace app;

  typecheck =
    pkgs.runCommand "workstation-pubsub-typecheck" { nativeBuildInputs = [ pkgs.nodejs ]; }
      ''
        cd ${workspace}
        node node_modules/typescript/bin/tsc --noEmit -p tsconfig.json
        touch $out
      '';

  tests =
    pkgs.runCommand "workstation-pubsub-tests"
      {
        nativeBuildInputs = [
          pkgs.esbuild
          pkgs.nodejs
        ];
        # the CLI cases spawn the shipped bundle, never a second one
        WORKSTATION_PUBSUB_BUNDLE = "${app}/lib/pubsub/main.js";
      }
      ''
        for test in bus options socket subscribe watch; do
          esbuild ${workspace}/test/$test.test.ts \
            --bundle --platform=node --format=esm --target=node24 \
            --outfile=$test.test.mjs
        done
        # a case that never settles fails the lane instead of hanging the build
        node --test --test-timeout=60000 bus.test.mjs options.test.mjs socket.test.mjs subscribe.test.mjs watch.test.mjs
        touch $out
      '';
}
