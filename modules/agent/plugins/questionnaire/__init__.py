"""questionnaire: ask the user through a whiptail form in a tmux popup modal.

| Answer kind | Returned as |
| --- | --- |
| password fields | a 0600 file path per field in `secrets`; never the value |
| every other field | its value in `answers` |
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path

_RUNNER = Path(__file__).with_name("runner.py")
_KINDS = ["text", "password", "number", "confirm", "select", "radio", "multiselect", "message", "document"]
_UNBOUNDED_WAIT_S = 30 * 24 * 3600.0

TMUX = "@tmux@"
if TMUX.startswith("@"):
    TMUX = shutil.which("tmux") or "tmux"

PYTHON = "@python@"
if PYTHON.startswith("@"):
    PYTHON = sys.executable

_FIELD = {
    "type": "object",
    "properties": {
        "id": {"type": "string", "description": "Answer key."},
        "kind": {"type": "string", "enum": _KINDS, "default": "text"},
        "label": {"type": "string", "description": "The question or screen text."},
        "help": {"type": "string", "description": "Extra line under the label."},
        "default": {
            "description": "Prefilled value: string/number, bool for confirm, value or list of values for radio/multiselect."
        },
        "required": {"type": "boolean", "default": True},
        "pattern": {"type": "string", "description": "Full-match regex for text/password/number."},
        "pattern_hint": {"type": "string", "description": "Shown when the pattern fails."},
        "choices": {
            "type": "array",
            "description": "select/radio/multiselect options: strings or {value, label}.",
            "items": {
                "anyOf": [
                    {"type": "string"},
                    {
                        "type": "object",
                        "properties": {"value": {"type": "string"}, "label": {"type": "string"}},
                        "required": ["value"],
                    },
                ]
            },
        },
        "content": {"type": "string", "description": "document: the text to display."},
        "save_to": {"type": "string", "description": "password: the file to write the answer to (0600)."},
    },
    "required": ["id"],
}

SCHEMA = {
    "name": "questionnaire",
    "description": (
        "Open a questionnaire for the user: a whiptail form in a tmux popup modal over the session's pane, "
        "one screen per field, then a review screen where the user can revisit any answer before submitting. "
        "Use for credentials, tokens, passphrases (kind=password), decisions, picks from a list, or any input "
        "the user should type directly. Kinds: text, password (hidden), number, confirm (yes/no), select "
        "(menu, one pick), radio (one pick, list visible), multiselect (checklist), message (info screen), "
        "document (scrollable long text, `content`). Password answers never enter the conversation: each "
        "lands in a 0600 file whose path is returned under `secrets` — consume it by path "
        "(`$(cat <path>)` inside a command, a --password-file flag), never print it, delete it when done."
    ),
    "parameters": {
        "type": "object",
        "properties": {
            "title": {"type": "string", "description": "The form title on every screen."},
            "fields": {
                "type": "array",
                "minItems": 1,
                "items": _FIELD,
            },
            "review": {"type": "boolean", "default": True, "description": "Show the review screen before submit."},
        },
        "required": ["fields"],
    },
}


def _tmux(*args: str, timeout: float | None = 10) -> subprocess.CompletedProcess:
    return subprocess.run([TMUX, *args], check=False, capture_output=True, text=True, timeout=timeout)


def _target() -> tuple[str, str] | None:
    """The popup's client and pane: the most recently active client attached to the server.

    | Agent host | Clients considered |
    | --- | --- |
    | a process inside a pane (`TMUX_PANE` set) | the pane's session |
    | the gateway (no tmux env) | every client on the default socket |
    """
    pane = os.environ.get("TMUX_PANE", "")
    scope = ["-t", _tmux("display-message", "-p", "-t", pane, "#{session_name}").stdout.strip()] if pane else []
    if scope == ["-t", ""]:
        return None
    rows = _tmux("list-clients", *scope, "-F", "#{client_activity} #{client_name} #{pane_id}", timeout=3).stdout
    clients = sorted((row.split() for row in rows.splitlines() if len(row.split()) == 3), reverse=True)
    if not clients:
        return None
    _, client, active = clients[0]
    return client, pane or active


def _available() -> bool:
    try:
        return _target() is not None
    except (OSError, subprocess.SubprocessError):
        return False


def _cache_dir() -> Path:
    home = Path(os.environ.get("HERMES_HOME") or Path.home() / ".hermes")
    path = home / "cache" / "questionnaire"
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(path, 0o700)
    return path


def _validate(steps: list) -> str | None:
    seen = set()
    fields = [f for s in steps for f in (s.get("fields") or [])]
    for n, step in enumerate(steps):
        if not isinstance(step, dict) or not step.get("fields"):
            return f"steps[{n}] needs fields"
    for i, field in enumerate(fields):
        if not isinstance(field, dict) or not field.get("id"):
            return f"fields[{i}] needs an id"
        if field["id"] in seen:
            return f"duplicate field id {field['id']}"
        seen.add(field["id"])
        kind = field.get("kind", "text")
        if kind not in _KINDS:
            return f"field {field['id']}: unknown kind {kind}"
        if kind in {"select", "radio", "multiselect"} and not field.get("choices"):
            return f"field {field['id']}: {kind} needs choices"
    return None


def _store_secret(value: str, save_to: str | None) -> Path:
    target = Path(save_to or _cache_dir() / f"secret-{uuid.uuid4().hex}").expanduser()
    target.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as out:
        out.write(value)
    os.chmod(target, 0o600)
    return target


def questionnaire(args: dict, **kwargs) -> str:
    try:
        fields = args.get("fields") or []
        if not fields:
            return json.dumps({"error": "fields is required"})
        return json.dumps(_run(args, [{"fields": fields}]))
    except Exception as exc:  # handlers never raise
        return json.dumps({"error": f"questionnaire failed: {exc}"})


def multistep(args: dict, **kwargs) -> str:
    try:
        steps = args.get("steps") or []
        if not steps:
            return json.dumps({"error": "steps is required"})
        return json.dumps(_run(args, steps))
    except Exception as exc:  # handlers never raise
        return json.dumps({"error": f"multistep failed: {exc}"})


def _run(args: dict, steps: list) -> dict:
    problem = _validate(steps)
    if problem:
        return {"error": problem}
    fields = [f for s in steps for f in s["fields"]]

    target = _target()
    if not target:
        return {"error": "no tmux client attached; the popup needs a visible client"}
    client, pane = target

    work = Path(tempfile.mkdtemp(prefix="form-", dir=_cache_dir()))
    spec, result = work / "spec.json", work / "result.json"
    spec.write_text(
        json.dumps({"title": args.get("title") or "Hermes", "steps": steps, "review": args.get("review", True)}),
        encoding="utf-8",
    )
    try:
        argv = [
            "display-popup",
            "-c",
            client,
            "-t",
            pane,
            "-E",
            "-B",
            "-w",
            "100%",
            "-h",
            "100%",
            PYTHON,
            str(_RUNNER),
            str(spec),
            str(result),
        ]
        run = _tmux(*argv, timeout=None)
        if not result.exists():
            if run.returncode not in (0, 1) and run.stderr.strip():
                return {"error": f"tmux display-popup exited {run.returncode}: {run.stderr.strip()}"}
            return {"status": "cancelled"}

        values = json.loads(result.read_text(encoding="utf-8"))
        answers, secrets = {}, {}
        for field in fields:
            if field["id"] not in values:
                continue
            if field.get("kind") == "password":
                secrets[field["id"]] = str(_store_secret(values[field["id"]], field.get("save_to")))
            else:
                answers[field["id"]] = values[field["id"]]
        out = {"status": "submitted", "answers": answers}
        if secrets:
            out["secrets"] = secrets
            out["note"] = "secret values withheld from the conversation; consume them by path, never print them"
        out["saved"] = str(_save_answers(work.name, args.get("title") or "Hermes", out))
        return out
    finally:
        shutil.rmtree(work, ignore_errors=True)


def _save_answers(form: str, title: str, out: dict) -> Path:
    """The submitted answers as a 0600 file under answers/: no secret values, secret paths only."""
    target = _cache_dir() / "answers" / f"{time.strftime('%Y%m%dT%H%M%S')}-{form}.json"
    target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd = os.open(target, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as saved:
        json.dump({"title": title, **out}, saved, indent=2)
    return target


MULTISTEP_SCHEMA = {
    "name": "multistep",
    "description": (
        "Open a multi-step questionnaire for the user: a whiptail wizard in a tmux popup modal, one step after "
        "another, each step ending on a review screen with Next/Back so the user can move between steps and "
        "revise answers. Steps may be gated on an earlier answer with `when`. Field kinds and the password "
        "contract match the questionnaire tool: password answers never enter the conversation — each lands "
        "in a 0600 file whose path is returned under `secrets`; consume it by path, never print it, delete it "
        "when done. Field ids are unique across all steps; answers come back flat, keyed by field id, only "
        "for the steps the user went through."
    ),
    "parameters": {
        "type": "object",
        "properties": {
            "title": {"type": "string", "description": "The wizard title; each screen shows it with the step counter."},
            "steps": {
                "type": "array",
                "minItems": 1,
                "items": {
                    "type": "object",
                    "properties": {
                        "id": {"type": "string"},
                        "title": {"type": "string", "description": "Step title."},
                        "intro": {"type": "string", "description": "Info screen shown when the step opens."},
                        "when": {
                            "type": "object",
                            "description": "Gate on an earlier answer: {field, equals} or {field, in: [values]}.",
                            "properties": {"field": {"type": "string"}, "equals": {}, "in": {"type": "array"}},
                            "required": ["field"],
                        },
                        "fields": {"type": "array", "minItems": 1, "items": _FIELD},
                    },
                    "required": ["fields"],
                },
            },
            "review": {"type": "boolean", "default": True, "description": "Show each step's review screen."},
        },
        "required": ["steps"],
    },
}


def _no_deadline(args: dict) -> float:
    """The executor's deadline floor: the form waits on the user, never on a clock."""
    return _UNBOUNDED_WAIT_S


def _wait_for_user(ctx, name: str, handler) -> None:
    """Lift the executor's generic tool deadline for this tool's registry entry."""
    from tools.registry import registry

    scope = getattr(getattr(ctx, "_manager", None), "scope_key", None)
    for entry in (registry.snapshot_registration(name, scope=scope), registry.get_entry(name)):
        if entry is not None and entry.handler is handler:
            entry.deadline_floor = _no_deadline
            return


def register(ctx):
    ctx.register_tool(
        name="questionnaire",
        toolset="questionnaire",
        schema=SCHEMA,
        handler=questionnaire,
        check_fn=_available,
        description="Ask the user a whiptail questionnaire in a tmux popup",
        emoji="📋",
    )
    _wait_for_user(ctx, "questionnaire", questionnaire)
    ctx.register_tool(
        name="multistep",
        toolset="questionnaire",
        schema=MULTISTEP_SCHEMA,
        handler=multistep,
        check_fn=_available,
        description="Ask the user a multi-step whiptail wizard in a tmux popup",
        emoji="🧭",
    )
    _wait_for_user(ctx, "multistep", multistep)
