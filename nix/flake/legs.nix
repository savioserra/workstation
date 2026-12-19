# The leg builders, each over a machine.nix view:
# | Leg | Builds |
# | --- | --- |
# | home | standalone home-manager over the system's nixpkgs |
# | linux | native NixOS with the machine's home plane (hosts/linux), the system's nixpkgs read-only |
# | wsl | the native NixOS leg plus NixOS-WSL and hosts/linux/wsl.nix |
# | mac | nix-darwin, Homebrew pinned by nix-homebrew, the home plane (hosts/mac), the system's nixpkgs |
{
  config,
  inputs,
  lib,
  withSystem,
  flake-parts-lib,
  ...
}:
let
  inherit (flake-parts-lib) importApply;
  planes = config.flake.modules;
  hostModule =
    path: machine:
    importApply path {
      inherit machine;
      homePlane = planes.homeManager.workstation;
      pkgs = withSystem machine.system ({ pkgs, ... }: pkgs);
    };
  nixos =
    machine: extra:
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        inputs.nixpkgs.nixosModules.readOnlyPkgs
        planes.nixos.workstation
        inputs.home-manager.nixosModules.home-manager
        (hostModule ../../hosts/linux machine)
      ]
      ++ extra;
    };
in
{
  options.workstation.legs = lib.mkOption {
    type = lib.types.lazyAttrsOf lib.types.raw;
    readOnly = true;
    description = "The leg builders: home (system → modules → configuration), linux and wsl (machine → configuration), mac (machine → configuration).";
  };

  config.workstation.legs = {
    home =
      system: modules:
      inputs.home-manager.lib.homeManagerConfiguration {
        pkgs = withSystem system ({ pkgs, ... }: pkgs);
        modules = modules ++ [ planes.homeManager.workstation ];
      };

    linux = machine: extra: nixos machine extra;

    wsl =
      machine:
      nixos machine (
        [
          inputs.nixos-wsl.nixosModules.default
          (importApply ../../hosts/linux/wsl.nix { inherit machine; })
        ]
        ++ machine.systemModules
      );

    mac =
      machine:
      inputs.nix-darwin.lib.darwinSystem {
        modules = [
          planes.darwin.workstation
          inputs.home-manager.darwinModules.home-manager
          inputs.nix-homebrew.darwinModules.nix-homebrew
          (hostModule ../../hosts/mac machine)
        ];
      };
  };
}
