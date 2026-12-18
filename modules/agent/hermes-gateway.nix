# The running gateway: its process-tree helpers (`programs.hermes.gatewayTree`)
# and its restart, the activate routine `restartHermesGateway`, keyed on the
# inputs the gateway loads at start.
# | Input | Source |
# | --- | --- |
# | the checkout HEAD | `~/.hermes/hermes-agent`, read at the routine's run |
# | the served plugins, the cli toolsets, the disabled MCP servers | the option tree, one store file |
# | Gateway | Routine |
# | --- | --- |
# | none running | records the inputs |
# | inputs recorded | nothing |
# | inputs moved, idle | `hermes gateway restart --detach`, records the inputs |
# | inputs moved, live sessions | the restart's own y/N on a tty; deferred without one |
# | the restart answers nonzero | deferred, the restart command named |
# | the switch inside the gateway's process tree | deferred, the restart command named |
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
      enabledPlugins = lib.filterAttrs (_: p: p.enable) hermes.plugins;
      inputs = pkgs.writeText "hermes-gateway-inputs" (
        builtins.toJSON {
          plugins = lib.mapAttrs (_: p: {
            source = "${p.source}";
            inherit (p) toolsets;
          }) enabledPlugins;
          inherit (hermes) cliToolsets disabledMcpServers;
        }
      );
    in
    {
      options.programs.hermes.gatewayTree = lib.mkOption {
        type = lib.types.package;
        readOnly = true;
        internal = true;
        default = pkgs.replaceVars ./files/hermes-gateway-tree.sh { jq = "${pkgs.jq}/bin/jq"; };
        defaultText = lib.literalExpression "files/hermes-gateway-tree.sh";
        description = "The gateway's process-tree shell functions (`gateway_pid`, `inside <pid>`), sourced by the agent's routines.";
      };

      config = ws.whenOn "agent" {
        workstation.routines.activate.restartHermesGateway = ''
          state="''${XDG_STATE_HOME:-$HOME/.local/state}/workstation"
          stamp="$state/hermes-gateway.inputs"
          head=$(${pkgs.git}/bin/git -C "$HOME/.hermes/hermes-agent" rev-parse HEAD 2>/dev/null || echo none)
          want="${inputs} $head"
          record() {
            mkdir -p "$state" && printf '%s\n' "$want" > "$stamp"
          }
          . ${hermes.gatewayTree}
          pid=$(gateway_pid)
          if [ -z "$pid" ]; then
            record
            echo "workstation: hermes gateway — none running"
          elif [ "$(cat "$stamp" 2>/dev/null)" = "$want" ]; then
            echo "workstation: hermes gateway — current (pid $pid)"
          elif inside "$pid"; then
            echo "workstation: hermes gateway restart deferred — this switch runs inside the gateway; from a shell outside it: hermes gateway restart" >&2
          elif ${hermes.package}/hermes-launcher gateway restart --detach; then
            record
            echo "workstation: hermes gateway restarted — its inputs moved"
          else
            echo "workstation: hermes gateway restart deferred — the restart answered nonzero (live sessions, or its message above); from a shell outside the gateway: hermes gateway restart" >&2
          fi
        '';
      };
    };
}
