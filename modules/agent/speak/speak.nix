# The member `agent/speak`: voice output for agents — the OpenCode plugin,
# the Kokoro engine and the `agent-speak` CLI. Any machine with a player
# speaks (afplay on darwin, paplay / pw-play / aplay on linux); a machine
# with none stays silent.
# | Piece | Source |
# | --- | --- |
# | the plugin | `opencode-plugin/`, linked into `~/.config/opencode/plugins/agent-speak` |
# | the engine | `engine/uv.lock`, through `uv run --frozen` on the Python and uv of `engine/mise.lock` |
# | the model, the voice bank | the pinned GitHub release assets (`fetchurl`) |
# | the settings | `workstation.agent.speak.*`, rendered to `~/.config/agent-speak/settings.json` |
# | the state | `~/.local/share/agent-speak` (venv, mise data, debug log, playback lock) |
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
      cfg = config.workstation.agent.speak;
      isLinux = pkgs.stdenv.hostPlatform.isLinux;

      engine = ./engine;
      plugin = ./opencode-plugin;

      model = pkgs.fetchurl {
        url = "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1/kokoro-v1.0.fp16.onnx";
        hash = "sha256-86KQ04T7snlm1GKQXHGkbO+eX9AFFrQN8yoLSv53rJY=";
      };
      voices = pkgs.fetchurl {
        url = "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1/voices-v1.0.bin";
        hash = "sha256-vKYQuDCOjZnzLm/kGX5+wBZ5Jk7+0MrJFA/pwp8fv30=";
      };

      cli = ws.script {
        name = "agent-speak";
        inputs = [
          pkgs.coreutils
          pkgs.mise
          pkgs.espeak-ng
        ]
        ++ lib.optional isLinux pkgs.pipewire;
        file = ./files/agent-speak.sh;
        prelude = ''
          project=${engine}
          model=${model}
          voices=${voices}
        '';
      };
    in
    ws.capability [ "agent" "speak" ] {
      description = "voice output for agents: the OpenCode plugin, the Kokoro engine, the agent-speak CLI";
      default = true;
      options = {
        voice = lib.mkOption {
          type = lib.types.str;
          default = "af_heart";
          description = "The Kokoro voice the summaries speak with.";
        };
        maxChars = lib.mkOption {
          type = lib.types.int;
          default = 240;
          description = "The upper bound of a spoken summary, in characters.";
        };
        speed = lib.mkOption {
          type = lib.types.float;
          default = 1.0;
          description = "The speaking speed multiplier.";
        };
      };

      config = lib.mkMerge [
        {
          xdg.configFile."opencode/plugins/agent-speak".source = plugin;
          xdg.configFile."agent-speak/settings.json".text = builtins.toJSON {
            enabled = true;
            inherit (cfg) maxChars speed voice;
          };
          home.packages = [ cli ];
        }
      ];
    };
}
