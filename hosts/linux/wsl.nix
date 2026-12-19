# The WSL additions to the native NixOS leg.
{ machine }:
{ lib, ... }:
{
  wsl = {
    enable = true;
    defaultUser = lib.mkIf (machine.user != "root") machine.user;
  };
}
