# The post-switch nvim sync: lua/config/sync.lua operations, each in its own
# headless nvim — plugins to lazy-lock.json, Mason tools to mason-lock.json,
# Tree-sitter parsers for the composed profile.
{ wsLib, ... }:
{
  flake.modules.homeManager.editor =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      ws = wsLib.capability { inherit config lib pkgs; };
      operations = [
        "lazy-restore"
        "mason"
        "treesitter"
      ];
    in
    {
      config = ws.whenOn "editor" {
        # stdin from /dev/null: a switch hands routines a tty with TERM unset
        workstation.routines.activate.nvimSync = ''
          export PATH="${
            lib.makeBinPath [
              pkgs.git
              pkgs.tree-sitter
            ]
          }:$PATH"
          export LAZYVIM_HEADLESS_SYNC=1
          rc=0
          for op in ${lib.concatStringsSep " " operations}; do
            echo "workstation: nvim sync $op"
            if ! ${pkgs.neovim}/bin/nvim --headless \
              -c "lua local ok, err = pcall(require('config.sync').run, '$op') if not ok then io.stderr:write(tostring(err) .. '\n') vim.cmd('cquit 1') end" \
              -c qall </dev/null; then
              echo "workstation: nvim sync $op failed" >&2
              rc=1
            fi
          done
          exit "$rc"
        '';
      };
    };
}
