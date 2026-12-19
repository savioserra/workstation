# The native NixOS leg: the host identity, mosh, nix-ld and the machine's
# home plane through home-manager. Applied by nix/flake/legs.nix with
# importApply; WSL adds hosts/linux/wsl.nix.
{
  machine,
  homePlane,
  pkgs,
}:
{ config, ... }:
{
  nixpkgs.pkgs = pkgs;

  workstation.enable = true;
  programs.mosh.enable = true;
  # mise-managed prebuilt toolchains exec through nix-ld
  programs.nix-ld = {
    enable = true;
    libraries = [ pkgs.stdenv.cc.cc ];
  };

  workstation.host = {
    name = machine.host;
    inherit (machine) user;
    homeDirectory = machine.home;
  };

  networking.hostName = config.workstation.host.name;
  users.users.${machine.user} = {
    inherit (machine) home;
    isNormalUser = machine.user != "root";
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    users.${machine.user}.imports = machine.homeModules ++ [ homePlane ];
  };

  system.stateVersion = "25.05";
}
