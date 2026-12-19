# The network domain: tailscale. Standalone linux runs the substrate's
# tailscaled unit (files/tailscaled-ensure.sh); NixOS and darwin run
# services.tailscale, following the operator home's workstation.network.enable.
# | Surface | Owner |
# | --- | --- |
# | `workstation.network.serve.<name>` | HTTPS paths on this node's tailnet name (files/tailscale-serve.sh): set each activation, removed by the routine `teardown.tailscaleServe<Name>` when the network leaves or the entry's path or target moves |
{ wsLib, ... }:
let
  systemPlane =
    { config, lib, ... }:
    let
      user = config.workstation.host.user;
    in
    {
      config =
        lib.mkIf
          (
            config.workstation.enable
            && user != null
            && config.home-manager.users.${user}.workstation.network.enable
          )
          {
            services.tailscale.enable = true;
          };
    };
in
{
  flake.modules.nixos.network = systemPlane;
  flake.modules.darwin.network = systemPlane;

  flake.modules.homeManager.network =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
      on = config.workstation.network.enable;
      ensure = ws.script {
        name = "workstation-tailscaled";
        inputs = [
          pkgs.coreutils
          pkgs.diffutils
          pkgs.gnugrep
        ];
        prelude = "TAILSCALE_PKG=${pkgs.tailscale}\n";
        file = ./files/tailscaled-ensure.sh;
      };
      report = ws.script {
        name = "tailscale-report";
        inputs = [
          pkgs.coreutils
          pkgs.gawk
          pkgs.jq
          pkgs.tailscale
        ];
        file = ./files/tailscale-report;
      };
      serves = config.workstation.network.serve;
      serve = ws.script {
        name = "workstation-tailscale-serve";
        inputs = [
          pkgs.jq
          pkgs.tailscale
        ];
        file = ./files/tailscale-serve.sh;
      };
      serveCall =
        action: entry:
        "${serve}/bin/workstation-tailscale-serve ${action} ${lib.escapeShellArg entry.path} ${lib.escapeShellArg entry.target}\n";
      routineName =
        name: "tailscaleServe${lib.toUpper (builtins.substring 0 1 name)}${builtins.substring 1 (-1) name}";
    in
    {
      options.workstation.network = {
        enable = lib.mkEnableOption "tailscale";
        serve = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                path = lib.mkOption {
                  # canonical: no trailing slash, no empty segment — two
                  # spellings of one path would pass the uniqueness assertion
                  type = lib.types.strMatching "/|(/[A-Za-z0-9._~-]+)+";
                  example = "/app";
                  description = "The path on this node's tailnet name: `https://<node>.<tailnet>.ts.net<path>`.";
                };
                target = lib.mkOption {
                  type = lib.types.str;
                  example = "http://127.0.0.1:8080";
                  description = "The local server the path proxies to.";
                };
              };
            }
          );
          default = { };
          description = "HTTPS paths on this node's tailnet name, each proxying to a local server; the camelCase name names the teardown routine.";
        };
      };

      config = lib.mkMerge [
        (lib.mkIf (on && serves != { }) {
          assertions =
            map (name: {
              assertion = builtins.match "[a-z][a-zA-Z0-9]*" name != null;
              message = "workstation.network.serve.${name}: a camelCase name ([a-z][a-zA-Z0-9]*) — it names a routine";
            }) (builtins.attrNames serves)
            # one path, one entry: nested paths are fine (the longest prefix
            # answers), a shared one would leave the last `on` serving
            ++ lib.mapAttrsToList (path: names: {
              assertion = builtins.length names == 1;
              message = "workstation.network.serve: ${lib.concatStringsSep ", " names} all claim the path ${path} — one entry per path";
            }) (lib.groupBy' (acc: n: acc ++ [ n ]) [ ] (n: serves.${n}.path) (builtins.attrNames serves));
          home.activation.tailscaleServe = lib.hm.dag.entryAfter (
            [ "writeBoundary" ] ++ lib.optional pkgs.stdenv.hostPlatform.isLinux "ensure-tailscaled"
          ) (lib.concatMapStrings (serveCall "on") (lib.attrValues serves));
          workstation.routines.teardown = lib.mapAttrs' (
            name: entry:
            lib.nameValuePair (routineName name) {
              owner = "network";
              # a moved path or target runs the old entry's off
              key = "serve ${entry.path} ${entry.target}";
              body = serveCall "off" entry;
            }
          ) serves;
        })
        (lib.mkIf (on && pkgs.stdenv.hostPlatform.isLinux) {
          home.packages = [
            pkgs.tailscale
            report
          ];
        })
        (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
          home.activation.ensure-tailscaled = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
            ${ensure}/bin/workstation-tailscaled ${if on then "on" else "off"} || true
          '';
        })
      ];
    };
}
