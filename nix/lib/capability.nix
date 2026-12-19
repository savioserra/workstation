# Capability helpers: the enable option and its gate, guarded contributions,
# the theme tokens, bash+zsh init; the payload helpers ride along.
{
  lib,
  pkgs,
  config,
}:
let
  # isOn [ "languages" "go" ]: every enable on the path holds; an
  # undeclared path fails the eval
  isOn =
    path:
    lib.all (n: lib.getAttrFromPath ([ "workstation" ] ++ lib.take n path ++ [ "enable" ]) config) (
      lib.range 1 (builtins.length path)
    );
in
import ./payload.nix { inherit lib pkgs; }
// {
  # capability [ "languages" "go" ] { description; default?; enable?; options?; config?; }
  # a path is <domain> or <domain>/<member>, the grammar of the selection verbs
  capability =
    path: spec:
    assert lib.assertMsg (builtins.elem (builtins.length path) [
      1
      2
    ]) "capability: the path ${lib.concatStringsSep "/" path} must be <domain> or <domain>/<member>";
    let
      specKeys = [
        "config"
        "default"
        "description"
        "enable"
        "options"
      ];
      unknown = builtins.filter (k: !(builtins.elem k specKeys)) (builtins.attrNames spec);
    in
    assert lib.assertMsg (unknown == [ ])
      "capability: ${lib.concatStringsSep "/" path}: unknown spec key(s) ${lib.concatStringsSep ", " unknown} (the known keys: ${lib.concatStringsSep ", " specKeys})";
    {
      options.workstation = lib.setAttrByPath path (
        {
          enable =
            lib.mkEnableOption spec.description
            // {
              default = spec.default or false;
            }
            // (spec.enable or { });
        }
        // (spec.options or { })
      );
      config = lib.mkIf (isOn path) (spec.config or { });
    };

  # whenOn "editor" | whenOn [ "languages" "go" ]: a contribution guarded
  # by every enable on the owner's path; an undeclared owner fails the eval
  whenOn = owner: lib.mkIf (isOn (lib.toList owner));

  # requireOn "network" "…": a requirement on another capability, checked
  # through the same enable walk without reaching into its option tree
  requireOn = owner: message: {
    assertions = [
      {
        assertion = isOn (lib.toList owner);
        inherit message;
      }
    ];
  };

  # themeTokens: the color map tokens per theme,
  # { <theme> = { name; appearance; palette; ansi; }; }; a capability maps
  # them into its own setup; empty without the theme domain
  themeTokens = lib.attrByPath [ "workstation" "theme" "tokens" ] { } config;

}
