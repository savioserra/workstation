# Hermes plugins authored here: entry symlinks under ~/.hermes/plugins,
# enabled in config.yaml by the toolsets ensure.
# | Plugin | Provides |
# | --- | --- |
# | questionnaire | `questionnaire`: a whiptail form in a tmux popup; password answers as 0600 files |
{ wsLib, ... }:
{
  flake.modules.homeManager.agent =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
      hermes = config.programs.hermes;
      enabled = lib.filterAttrs (_: plugin: plugin.enable) hermes.plugins;
    in
    {
      options.programs.hermes.plugins = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              enable = lib.mkEnableOption "serving and enabling this plugin";
              source = lib.mkOption {
                type = lib.types.path;
                description = "The plugin tree as a store path.";
              };
              toolsets = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Toolsets the plugin registers, added to platform_toolsets.cli.";
              };
            };
          }
        );
        default = { };
        description = "Plugins served to ~/.hermes/plugins as entry symlinks and listed in plugins.enabled.";
      };

      config = ws.whenOn "agent" {
        programs.hermes.plugins.questionnaire = {
          enable = lib.mkDefault true;
          toolsets = [ "questionnaire" ];
          source = pkgs.runCommand "hermes-plugin-questionnaire" { } ''
            cp -r ${./plugins/questionnaire} $out
            chmod -R u+w $out
            substituteInPlace $out/runner.py --replace-fail @whiptail@ ${lib.getExe' pkgs.newt "whiptail"}
            substituteInPlace $out/__init__.py --replace-fail @tmux@ ${lib.getExe pkgs.tmux}
            substituteInPlace $out/__init__.py --replace-fail @python@ ${lib.getExe pkgs.python3}
          '';
        };

        home.file = lib.mapAttrs' (
          name: plugin: lib.nameValuePair ".hermes/plugins/${name}" { inherit (plugin) source; }
        ) enabled;
      };
    };
}
