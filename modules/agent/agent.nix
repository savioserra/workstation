# The agent domain: the OpenCode and Orca runtimes, the agent memory.
# | File | Owns |
# | --- | --- |
# | opencode.nix | OpenCode and its served skill |
# | memory.nix | the member `agent/memory`: the Hindsight server, local or remote, and its OpenCode client |
# | orca.nix | the member `agent/orca`: the Orca app, its CLI and its tailnet server |
{ wsLib, ... }:
{
  imports = [
    ./opencode.nix
    ./memory.nix
    ./orca.nix
  ];

  flake.modules.homeManager.agent =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
    in
    ws.capability [ "agent" ] {
      description = "the OpenCode and Orca agent runtimes and the agent memory";
      default = true;
    };
}
