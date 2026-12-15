# The terminal domain: eza (ls), the prompt (starship, ble.sh), btop, mosh
# and the tmux multiplexer.
# | File | Owns |
# | --- | --- |
# | terminal.nix | eza |
# | terminal-prompt.nix | starship, its theme consumers (the prompt, the in-tmux prompt), ble.sh |
# | terminal-mosh.nix | mosh and the session-vars mosh-server wrapper |
# | terminal-btop.nix | btop and its theme consumer |
# | terminal-colors.nix | the terminal's own colors: the pick's background and foreground as OSC sequences |
# | ghostty/ghostty.nix | the Ghostty app: nixpkgs' build and the XDG default terminal on linux, the pinned signed bundle in the home's Applications on macOS |
# | tmux/tmux.nix | the tmux multiplexer, the tmux2k status bar, the theme consumer, the pane border's prompt context |
{ wsLib, ... }:
{
  imports = [
    ./ghostty/ghostty.nix
    ./terminal-btop.nix
    ./terminal-colors.nix
    ./terminal-mosh.nix
    ./terminal-prompt.nix
    ./tmux/tmux.nix
  ];

  flake.modules.homeManager.terminal =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
    in
    ws.capability [ "terminal" ] {
      description = "eza, starship, ble.sh, mosh, btop and tmux";
      default = true;
      config = {
        programs.eza = {
          enable = true;
          icons = "auto";
          extraOptions = [ "--group-directories-first" ];
        };
        home.shellAliases.ls = "eza -lh";
      };
    };
}
