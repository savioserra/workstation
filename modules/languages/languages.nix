# The languages domain: the members are the granularity; the domain owns the
# mise plane — the global config (the members' pins merge into its [tools]
# table) and the activation; a pinned tool installs on first use.
# | Shell | Activation |
# | --- | --- |
# | interactive bash, zsh | the cd hook (`mise activate`), after the direnv hook |
# | login bash, zsh (`bash -lc`, a login session, the processes it starts) | mise's shims on PATH: each tool resolved for the directory it runs in |
# | every apply | the shims re-linked to the profile's mise |
{ wsLib, ... }:
{
  imports = [
    ./elixir/elixir.nix
    ./go/go.nix
    ./node/node.nix
    ./typescript/typescript.nix
  ];

  flake.modules.homeManager.languages =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
      cfg = config.workstation.languages;
      mise = lib.getExe pkgs.mise;
      bashCompletion = pkgs.runCommand "mise-bash-completion.bash" { } ''
        ${mise} completion bash --include-bash-completion-lib > $out
      '';
    in
    ws.capability [ "languages" ] {
      description = "the language toolchains";
      default = true;
      options.tools = lib.mkOption {
        type = lib.types.attrsOf (lib.types.either lib.types.str (lib.types.attrsOf lib.types.anything));
        default = { };
        description = "mise tool pins merged from the enabled members into the global config's [tools] table.";
      };
      config = {
        programs.mise = {
          enable = true;
          # the domain owns placement: the activation rides after the direnv
          # hook, so mise tools keep PATH precedence over later rc lines
          enableBashIntegration = false;
          enableZshIntegration = false;
          globalConfig = lib.mkIf (cfg.tools != { }) { tools = cfg.tools; };
        };

        programs.bash.initExtra = lib.mkOrder 1990 ''
          eval "$(${mise} activate bash)"
          source ${bashCompletion}
        '';
        programs.zsh.initContent = lib.mkOrder 1990 ''
          eval "$(${mise} activate zsh)"
        '';
        programs.bash.profileExtra = ''
          eval "$(${mise} activate bash --shims)"
        '';
        programs.zsh.profileExtra = ''
          eval "$(${mise} activate zsh --shims)"
        '';
        # the shims link to the profile's mise, whichever mise wrote them
        home.activation.miseShims = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
          run ${config.home.profileDirectory}/bin/mise reshim --force </dev/null ||
            echo "workstation: mise shims not re-linked — mise reshim --force"
        '';
      };
    };
}
