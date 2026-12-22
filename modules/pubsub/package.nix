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
        ];
      }
      ''
        mkdir -p $out/lib/pubsub $out/bin
        esbuild ${workspace}/src/main.ts \
          --bundle --platform=node --format=esm --target=node24 \
          --outfile=$out/lib/pubsub/main.js
        sed \
          -e "s|@NODE@|${pkgs.nodejs}/bin/node|g" \
          -e "s|@MAIN@|$out/lib/pubsub/main.js|g" \
          -e "s|@JQ@|${pkgs.jq}/bin/jq|g" \
          -e "s|@SOCAT@|${pkgs.socat}/bin/socat|g" \
          -e "s|@ID@|${pkgs.coreutils}/bin/id|g" \
          -e "s|@DARWIN@|${if pkgs.stdenv.hostPlatform.isDarwin then "1" else "0"}|g" \
          ${./files/workstation-pubsub.sh} >$out/bin/workstation-pubsub
        chmod 0755 $out/bin/workstation-pubsub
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
        # the CLI cases spawn the shipped bundle and CLI, never a second one
        WORKSTATION_PUBSUB_BUNDLE = "${app}/lib/pubsub/main.js";
        WORKSTATION_PUBSUB_BIN = "${app}/bin/workstation-pubsub";
      }
      ''
        for test in bus options publish socket subscribe watch; do
          esbuild ${workspace}/test/$test.test.ts \
            --bundle --platform=node --format=esm --target=node24 \
            --outfile=$test.test.mjs
        done
        # a case that never settles fails the lane instead of hanging the build
        node --test --test-timeout=60000 bus.test.mjs options.test.mjs publish.test.mjs socket.test.mjs subscribe.test.mjs watch.test.mjs
        touch $out
      '';
}
