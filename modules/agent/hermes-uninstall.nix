# The hermes uninstall: the teardown routine `hermesUninstall`, run by the
# outgoing generation before a switch to one without the agent capability;
# the cases: files/hermes-uninstall.sh.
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

      uninstall = ws.script {
        name = "workstation-hermes-uninstall";
        inputs = [ pkgs.git ];
        file = ./files/hermes-uninstall.sh;
        prelude = ''
          launcher=${hermes.package}/hermes-launcher
          # shellcheck source=/dev/null
          . ${hermes.gatewayTree}
        '';
      };
    in
    {
      config = ws.whenOn "agent" {
        workstation.routines.teardown.hermesUninstall = {
          owner = "agent";
          # hermes leaving an agent that stays on runs it too
          key = "hermes";
          body = ''
            ${uninstall}/bin/workstation-hermes-uninstall
          '';
        };
      };
    };
}
