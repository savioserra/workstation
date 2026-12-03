# The cli session toolsets, the disabled MCP servers and the enabled plugins, converged into
# config.yaml at apply by workstation-hermes-toolsets; the tool search mode through
# `hermes config set`.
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
      launcher = "${hermes.package}/hermes-launcher";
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
        home.activation.ensure-hermes-tool-search =
          lib.hm.dag.entryAfter
            [
              "ensure-hermes-checkout"
              "ensure-hermes-toolsets"
            ]
            ''
              if [ -f "$HOME/.hermes/config.yaml" ] &&
                [ "$(${launcher} config get tools.tool_search.enabled </dev/null 2>/dev/null)" != ${lib.escapeShellArg hermes.toolSearch} ]; then
                if ${launcher} config set tools.tool_search.enabled ${lib.escapeShellArg hermes.toolSearch} </dev/null >/dev/null 2>&1; then
                  echo "workstation: hermes tool search set to ${hermes.toolSearch}"
                else
                  echo "workstation: hermes tool search ensure deferred — config set failed"
                fi
              fi
            '';

        home.activation.ensure-hermes-toolsets = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          ${toolsets pkgs}/bin/workstation-hermes-toolsets \
            "$HOME/.hermes/config.yaml" \
            "${lib.concatStringsSep "," hermes.cliToolsets}" \
            "${lib.concatStringsSep "," hermes.disabledMcpServers}" \
            "${lib.concatStringsSep "," (lib.attrNames enabledPlugins)}" \
            "${lib.concatStringsSep "," (lib.concatMap (p: p.toolsets) (lib.attrValues enabledPlugins))}"
        '';
      };
    };
}
