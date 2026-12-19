# The system plane on NixOS and nix-darwin: operator-supplied system
# packages. Capability tools stay in the home plane that owns them.
{
  config,
  lib,
  ...
}:
let
  cfg = config.workstation;
in
{
  options.workstation = {
    enable = lib.mkEnableOption "the workstation substrate (the system plane of the nixpkgs-native monorepo)";

    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Additional system packages for this host's workstation plane.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = cfg.extraPackages;
  };
}
