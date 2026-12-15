# The pubsub app's derivations: the workspace, the bundle, its typecheck and
# its tests.
{ pkgs }:
let
  npmDepsHash = "sha256-6jZqW11h8VG00egyI4uMN2Nj8qWzsAZ/1VZYtNOKPx0=";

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
in
{
  inherit workspace;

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
      }
      ''
        esbuild ${workspace}/test/bus.test.ts \
          --bundle --platform=node --format=esm --target=node24 \
          --outfile=test.mjs
        node --test test.mjs
        touch $out
      '';
}
