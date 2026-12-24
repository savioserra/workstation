#!/usr/bin/env python3
"""agent-speak: speak text out loud on this machine.

Primary engine: Kokoro-82M (local neural TTS, offline; ONNX CPU).
Playback: afplay (darwin), paplay / pw-play / aplay (linux).
Fallback voice: macOS `say` with the best downloaded Premium/Enhanced voice.

The model and voice-bank paths arrive from the environment (the nix wrapper
prelude); the defaults keep a manually installed copy working.

Usage:
  agent-speak "message" [--voice af_heart] [--speed 1.0] [--interrupt] [--stop]
  agent-speak --list-voices
"""
import argparse
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

BASE = pathlib.Path(os.environ.get("AGENT_SPEAK_DATA", pathlib.Path.home() / ".local/share/agent-speak"))
MODELS = BASE / "models"
MODEL = pathlib.Path(os.environ.get("AGENT_SPEAK_MODEL", MODELS / "kokoro-v1.0.onnx"))
VOICES = pathlib.Path(os.environ.get("AGENT_SPEAK_VOICES", MODELS / "voices-v1.0.bin"))
LOCK = BASE / "lock"
PID_FILE = BASE / "playback.pid"

IS_DARWIN = sys.platform == "darwin"
IS_LINUX = sys.platform.startswith("linux")

# Kokoro voice shortlist, best first (a=American English, b=British).
KOKORO_VOICES = [
    "af_heart", "af_bella", "af_nicole", "af_sky", "af_alloy",
    "am_michael", "am_fenrir", "am_adam",
    "bf_emma", "bf_isabella", "bm_george", "bm_lewis",
]

# Playback backends per platform, best first. A machine with none of them
# stays silent: speaking is best-effort, never an error.
LINUX_PLAYERS = ["paplay", "pw-play", "aplay"]


def player() -> str | None:
    if IS_DARWIN:
        return shutil.which("afplay")
    for name in LINUX_PLAYERS:
        found = shutil.which(name)
        if found:
            return found
    return None


def acquire_lock(timeout_s: float = 30.0) -> bool:
    """Serialize playback so messages don't overlap."""
    deadline = time.monotonic() + timeout_s
    while True:
        try:
            LOCK.mkdir(parents=True)
            return True
        except FileExistsError:
            if time.monotonic() >= deadline:
                return False
            time.sleep(0.1)


def release_lock():
    shutil.rmtree(LOCK, ignore_errors=True)


def stop_playback():
    try:
        if PID_FILE.exists():
            pid = int(PID_FILE.read_text().strip())
            subprocess.run(["kill", str(pid)], capture_output=True)
            PID_FILE.unlink(missing_ok=True)
    except (ValueError, OSError):
        pass
    # our temp wavs carry the prefix; this reaches every player we spawn
    subprocess.run(["pkill", "-f", "agent-speak-"], capture_output=True)
    subprocess.run(["pkill", "-x", "say"], capture_output=True)


def best_say_voice() -> str | None:
    """Best downloaded macOS voice: Premium > Enhanced, en_US > other English."""
    try:
        out = subprocess.run(
            ["say", "-v", "?"], capture_output=True, text=True, timeout=5
        ).stdout
    except Exception:
        return None
    candidates = []
    for line in out.splitlines():
        m = re.match(r"^(.+?)\s{2,}(\w{2,3}_\w{2,4})\b", line)
        if not m:
            continue
        name, lang = m.group(1).strip(), m.group(2)
        quality = 2 if "(Premium)" in line else 1 if "(Enhanced)" in line else 0
        if quality and lang.startswith("en"):
            candidates.append((quality, 1 if lang == "en_US" else 0, name))
    candidates.sort(reverse=True)
    return candidates[0][2] if candidates else None


def speak_say(text: str, speed: float):
    if not IS_DARWIN:
        return
    voice = best_say_voice()
    cmd = ["say"]
    if voice:
        cmd += ["-v", voice]
    if speed != 1.0:
        cmd += ["-r", str(int(200 * speed))]
    cmd.append(text)
    proc = subprocess.Popen(cmd)
    PID_FILE.write_text(str(proc.pid))
    proc.wait()


def play(wav: str) -> bool:
    """Play through the platform player. False when the machine has none."""
    found = player()
    if not found:
        print("agent-speak: no audio player on this machine — staying silent", file=sys.stderr)
        return False
    proc = subprocess.Popen([found, wav])
    PID_FILE.write_text(str(proc.pid))
    proc.wait()
    return True


def speak_kokoro(text: str, voice: str, speed: float) -> bool:
    """Synthesize + play with Kokoro. False when the engine is unavailable."""
    if not MODEL.exists() or not VOICES.exists():
        return False
    try:
        from kokoro_onnx import Kokoro  # type: ignore
        import soundfile as sf  # type: ignore
    except ImportError:
        return False
    try:
        engine = Kokoro(str(MODEL), str(VOICES))
        samples, rate = engine.create(
            text, voice=voice, speed=speed, lang="en-us"
        )
    except Exception as exc:
        print(f"kokoro failed: {exc}", file=sys.stderr)
        return False
    fd, wav = tempfile.mkstemp(suffix=".wav", prefix="agent-speak-")
    os.close(fd)
    sf.write(wav, samples, rate)
    try:
        spoken = play(wav)
    finally:
        try:
            os.unlink(wav)
        except OSError:
            pass
    return spoken


def speak_say_platform(text: str, speed: float) -> bool:
    """The fallback voice; False when the platform has none."""
    if not IS_DARWIN:
        return False
    speak_say(text, speed)
    return True


# Never synthesize anything that looks like a credential. Single choke point
# for both the OpenCode tools and the auto turn-end summary.
SECRET_PATTERNS = [
    r"\bsk-[A-Za-z0-9_-]{16,}\b",            # OpenAI-style keys
    r"\bsk-ant-[A-Za-z0-9_-]{16,}\b",        # Anthropic
    r"\bgh[pousr]_[A-Za-z0-9]{20,}\b",       # GitHub tokens
    r"\bgithub_pat_[A-Za-z0-9_]{20,}\b",     # GitHub fine-grained
    r"\bAKIA[0-9A-Z]{16}\b",                 # AWS access keys
    r"\bxox[baprs]-[A-Za-z0-9-]{10,}\b",     # Slack tokens
    r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b",  # JWT
    r"\bBearer\s+[A-Za-z0-9._-]{16,}\b",     # bearer headers
    r"\b[0-9a-fA-F]{32,}\b",                 # long hex secrets / hashes
]
_SECRET_RE = [re.compile(p) for p in SECRET_PATTERNS]


def redact(text: str) -> str:
    for rx in _SECRET_RE:
        text = rx.sub(" [redacted] ", text)
    return text


def main():
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("text", nargs="*")
    ap.add_argument("--voice", default="af_heart")
    ap.add_argument("--speed", type=float, default=1.0)
    ap.add_argument("--engine", choices=["auto", "kokoro", "say"], default="auto")
    ap.add_argument("--interrupt", action="store_true", help="stop current speech, then speak")
    ap.add_argument("--stop", action="store_true", help="stop current speech and exit")
    ap.add_argument("--list-voices", action="store_true")
    args = ap.parse_args()

    if args.list_voices:
        for v in KOKORO_VOICES:
            print(v)
        return

    if args.stop:
        stop_playback()
        return

    text = " ".join(args.text).strip()
    if not text:
        print("no text given", file=sys.stderr)
        sys.exit(2)
    if len(text) > 2000:
        text = text[:2000]
    text = redact(text)

    if args.interrupt:
        stop_playback()
        try:
            shutil.rmtree(LOCK, ignore_errors=True)
        except OSError:
            pass

    if not acquire_lock():
        print("another speech is playing", file=sys.stderr)
        sys.exit(1)
    try:
        spoken = False
        if args.engine in ("auto", "kokoro"):
            spoken = speak_kokoro(text, args.voice, args.speed)
        if not spoken:
            spoken = speak_say_platform(text, args.speed)
        if not spoken and not player():
            sys.exit(0)  # a machine with no audio stays silent, not failed
    finally:
        release_lock()


if __name__ == "__main__":
    main()
