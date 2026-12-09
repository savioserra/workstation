# The research plugin's Hindsight wiring: the address, the tenant and the
# bank, rendered where the plugin reads them (the agent's home).
# | Option | Meaning |
# | --- | --- |
# | api | the Hindsight API address |
# | tenant | the tenant id whose key the plugin mints |
# | bank | the memory bank the documents land in |
#
# The tenant SECRET never lands here: it comes from the environment
# (HINDSIGHT_TENANT_SECRET), never from a rendered file.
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
      research = config.programs.hermes.research;
      home = config.home.homeDirectory;
    in
    {
      options.programs.hermes.research = {
        api = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "The Hindsight API address; null leaves the plugin unconfigured (its tool reports the gap).";
        };
        tenant = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "The tenant id whose key the plugin mints (the secret comes from the environment).";
        };
        bank = lib.mkOption {
          type = lib.types.str;
          default = "research";
          description = "The memory bank the fetched documents land in.";
        };
      };

      config = ws.whenOn "agent" {
        home.file.".hermes/research.json" = lib.mkIf (research.api != null && research.tenant != null) {
          text = builtins.toJSON {
            inherit (research) api tenant bank;
            secret_file = config.workstation.secrets.envFile;
          };
        };
      };
    };
}
