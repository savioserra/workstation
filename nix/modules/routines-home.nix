# The routine registry, home plane: shell routines any home module registers
# per lifecycle event, composed into one tree (`<event>/<name>` plus
# `manifest.json`) carried at the home generation's root
# (`workstation-routines`) and baked into the switch driver as its outgoing
# tree.
# | Event | Runs | Routines of | Failure |
# | --- | --- | --- | --- |
# | teardown | after the build, before the incoming activation, when its owner is off in the incoming generation or its key is absent among the owner's incoming teardowns | the outgoing generation | stops the switch |
# | activate | after the incoming activation and its receipt | the incoming generation | reports |
# The manifest: `on`, the capability paths enabled in this generation;
# `teardown`, each teardown's owner and key. A teardown's name is a label:
# renaming one never runs it.
{
  config,
  options,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.workstation.routines;

  routine =
    event: name: text:
    pkgs.writeShellScript "workstation-routine-${event}-${name}" text;

  # the capability paths (`<domain>`, `<domain>/<member>`) with an enable
  # option, each with its effective state
  hasEnable = o: !(lib.isOption o) && lib.isOption (o.enable or null);
  capabilities = lib.concatLists (
    lib.mapAttrsToList (
      d: o:
      lib.optionals (hasEnable o) (
        [
          {
            path = d;
            on = config.workstation.${d}.enable;
          }
        ]
        ++ lib.concatLists (
          lib.mapAttrsToList (
            m: mo:
            lib.optional (hasEnable mo) {
              path = "${d}/${m}";
              on = config.workstation.${d}.enable && config.workstation.${d}.${m}.enable;
            }
          ) o
        )
      )
    ) options.workstation
  );
  paths = map (c: c.path) capabilities;

  manifest = {
    on = map (c: c.path) (builtins.filter (c: c.on) capabilities);
    teardown = lib.mapAttrs (_: t: { inherit (t) owner key; }) cfg.teardown;
  };

  tree = pkgs.runCommand "workstation-routines" { } (
    ''
      mkdir -p $out/teardown $out/activate
      cp ${pkgs.writeText "workstation-routines-manifest.json" (builtins.toJSON manifest)} $out/manifest.json
    ''
    + lib.concatStrings (
      lib.mapAttrsToList (name: t: ''
        ln -s ${routine "teardown" name t.body} $out/teardown/${name}
      '') cfg.teardown
    )
    + lib.concatStrings (
      lib.mapAttrsToList (name: text: ''
        ln -s ${routine "activate" name text} $out/activate/${name}
      '') cfg.activate
    )
  );

  badNames = lib.concatMap (
    event:
    map (name: "${event}.${name}") (
      builtins.filter (name: builtins.match "[a-z][a-zA-Z0-9]*" name == null) (
        builtins.attrNames cfg.${event}
      )
    )
  ) (builtins.attrNames cfg);

  badOwners = lib.mapAttrsToList (name: t: "teardown.${name} (owner ${t.owner})") (
    lib.filterAttrs (_: t: !(builtins.elem t.owner paths)) cfg.teardown
  );

  badKeys = lib.mapAttrsToList (name: t: "teardown.${name} (owner ${t.owner})") (
    lib.filterAttrs (_: t: !(lib.hasInfix "/" t.owner) && t.key == null) cfg.teardown
  );
in
{
  options.workstation = {
    routines = {
      teardown = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              owner = lib.mkOption {
                type = lib.types.str;
                example = "agent/memory";
                description = "The capability path whose departure runs the teardown: it runs when the owner is off in the incoming generation.";
              };
              key = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "The identity of the state the teardown undoes: it also runs when no incoming teardown of the same owner carries this key (the state moved). Null: the owner's departure only — a domain-level owner (a path with no member) takes a key, since the domain stays on while one of its features leaves.";
              };
              body = lib.mkOption {
                type = lib.types.lines;
                description = "The shell body.";
              };
            };
          }
        );
        default = { };
        description = "Routines run before a switch activates a generation the owner left or the key moved in: the outgoing generation's undo of the activation state its capability created. A failed teardown stops the switch before the activation. Keyed by a camelCase label; renaming one never runs it.";
      };
      activate = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Routines run after a switch's activation and receipt, on every verb (apply, sync, update, rollback): the incoming generation's. A failed routine reports and never fails the switch. Keyed by a camelCase routine name; the value is the shell body.";
      };
    };

    switch.routines = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      description = "The composed routine tree: the switch driver's outgoing tree, carried at the generation's root as workstation-routines.";
    };
  };

  config = {
    assertions = [
      {
        assertion = badNames == [ ];
        message = "workstation.routines: routine names are camelCase identifiers ([a-z][a-zA-Z0-9]*): ${toString badNames}";
      }
      {
        assertion = badOwners == [ ];
        message = "workstation.routines: a teardown's owner is a capability path with an enable (workstation selected lists them): ${lib.concatStringsSep ", " badOwners}";
      }
      {
        assertion = badKeys == [ ];
        message = "workstation.routines: a teardown under a domain-level owner carries a key, or it never runs when only one of the domain's features leaves: ${lib.concatStringsSep ", " badKeys}";
      }
    ];
    workstation.switch.routines = tree;
    home.extraBuilderCommands = ''
      ln -s ${tree} $out/workstation-routines
    '';
  };
}
