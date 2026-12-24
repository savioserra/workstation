# The agent domain: the hermes and OpenCode runtimes, the agent memory, the
# voice output.
# | File | Owns |
# | --- | --- |
# | opencode.nix | OpenCode and its served skill |
# | memory.nix | the member `agent/memory`: the Hindsight server, local or remote, and its OpenCode client |
# | speak.nix | the member `agent/speak`: voice output for agents — the OpenCode plugin, the Kokoro engine, the CLI |
# | hermes-pin.nix | the pin, the interpreter floor, the pin manifest, the checkout ensure |
# | hermes-launcher.nix | the launcher derivation and its PATH links |
# | hermes-skills.nix | served skills, the authored skills, the bundled-name guard |
# | hermes-toolsets.nix | cli toolsets, disabled MCP servers, enabled plugins, the tool search mode |
# | hermes-plugins.nix | authored plugins and their entry symlinks |
# | hermes-skin.nix | a skin per theme, the pick's skin subscriber |
# | hermes-gateway.nix | the gateway's process-tree helpers, the running gateway's restart on moved inputs |
# | hermes-uninstall.nix | the teardown: the upstream uninstall when the capability leaves |
{ wsLib, ... }:
{
  imports = [
    ./opencode.nix
    ./memory.nix
    ./speak/speak.nix
    ./hermes-pin.nix
    ./hermes-launcher.nix
    ./hermes-skills.nix
    ./hermes-toolsets.nix
    ./hermes-plugins.nix
    ./hermes-skin.nix
    ./hermes-gateway.nix
    ./hermes-uninstall.nix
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
      description = "the hermes and OpenCode agent runtimes and their served skills";
      default = true;
    };
}
