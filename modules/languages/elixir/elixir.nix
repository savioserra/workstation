# The elixir member: the mise-pinned beam toolchain and its editor profile
# entry.
{ wsLib, ... }:
{
  flake.modules.homeManager.languages =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      lang = wsLib.language { inherit config lib pkgs; };
    in
    lang.language [ "languages" "elixir" ] {
      description = "the beam toolchain and its editor profile";
      tools = {
        # the otp-suffixed build: an unsuffixed pin pairs down to an older
        # otp build in the elixir registry
        elixir = "1.20.5-otp-28";
        erlang = {
          version = "28.5.0.8";
          # prebuilt platforms only — never a kerl source build
          compile = false;
        };
      };
      editor = {
        extras = [ "lang.elixir" ];
        plugin = ./files/languages/plugins/elixir.lua;
      };
    };
}
