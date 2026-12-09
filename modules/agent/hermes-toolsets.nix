# The cli session toolsets, the disabled MCP servers, the enabled plugins and the tool
# search mode, converged into config.yaml at apply by workstation-hermes-toolsets.
{ wsLib, ... }:
let
  toolsets =
    pkgs:
    (wsLib.payload {
      inherit pkgs;
      inherit (pkgs) lib;
    }).script
      {
        name = "workstation-hermes-toolsets";
        inputs = [ pkgs.python3 ];
        file = ./files/hermes-toolsets.sh;
      };
in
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
      enabledPlugins = lib.filterAttrs (_: p: p.enable) hermes.plugins;
    in
    {
      options.programs.hermes = {
        cliToolsets = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            "browser"
            "clarify"
            "code_execution"
            "computer_use"
            "connections"
            "context_engine"
            "cronjob"
            "delegation"
            "file"
            "memory"
            "session_search"
            "skills"
            "terminal"
            "todo"
            "vision"
            "web"
          ];
          description = "The cli session toolsets config.yaml carries — converged by the toolsets ensure; per-session divergence goes through this option, not hand edits.";
        };

        disabledMcpServers = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "MCP servers kept disabled in config.yaml (the machine's own entries; the tracked tree names none).";
        };

        toolSearch = lib.mkOption {
          type = lib.types.enum [
            "auto"
            "on"
            "off"
          ];
          default = "off";
          description = "`tools.tool_search.enabled` in config.yaml: `off` keeps every tool directly in the session's tool list, the plugin tools included — no tool_search bridge.";
        };
      };

      config = ws.whenOn "agent" {
        home.activation.ensure-hermes-toolsets = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          ${toolsets pkgs}/bin/workstation-hermes-toolsets \
            "$HOME/.hermes/config.yaml" \
            "${lib.concatStringsSep "," hermes.cliToolsets}" \
            "${lib.concatStringsSep "," hermes.disabledMcpServers}" \
            "${lib.concatStringsSep "," (lib.attrNames enabledPlugins)}" \
            "${lib.concatStringsSep "," (lib.concatMap (p: p.toolsets) (lib.attrValues enabledPlugins))}" \
            "${hermes.toolSearch}"
        '';
      };
    };
}
