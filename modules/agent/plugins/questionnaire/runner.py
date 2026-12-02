"""questionnaire popup body: drive whiptail through a form spec, write the result.

usage: runner.py <spec.json> <result.json>
spec: {title, review, fields} or {title, review, steps: [{id, title, intro, when, fields}]}

| Field kind | whiptail widget | Value |
| --- | --- | --- |
| text | --inputbox | string |
| password | --passwordbox | string, routed to a secret file by the plugin |
| number | --inputbox, numeric check | int or float |
| confirm | --yesno | bool |
| select | --menu | one choice value |
| radio | --radiolist | one choice value |
| multiselect | --checklist | list of choice values |
| message | --msgbox | none (display only) |
| document | --textbox | none (display only, scrollable) |

exit: 0 submitted, 1 cancelled
"""

import json
import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

WHIPTAIL = "@whiptail@"
if WHIPTAIL.startswith("@"):
    WHIPTAIL = shutil.which("whiptail") or "whiptail"

ENTRY = {"text", "password", "number"}
DISPLAY = {"message", "document"}


class Cancel(Exception):
    pass


def size(lines: int = 0) -> tuple[int, int]:
    cols, rows = shutil.get_terminal_size((100, 30))
    return min(rows - 2, max(8, lines + 7)), min(cols - 4, 100)


def whip(args: list[str], title: str) -> tuple[int, str]:
    """Run whiptail; the answer arrives on fd 3."""
    r, w = os.pipe()
    pid = os.fork()
    if pid == 0:
        os.close(r)
        os.dup2(w, 3)
        os.execv(WHIPTAIL, [WHIPTAIL, "--title", title, "--output-fd", "3", *args])
    os.close(w)
    with os.fdopen(r) as pipe:
        out = pipe.read()
    _, status = os.waitpid(pid, 0)
    return os.waitstatus_to_exitcode(status), out


def choices(field: dict) -> list[dict]:
    return [c if isinstance(c, dict) else {"value": str(c), "label": str(c)} for c in field.get("choices", [])]


def ask(field: dict, title: str, current):
    kind = field.get("kind", "text")
    label = field.get("label") or field.get("id", "")
    if field.get("help"):
        label += "\n\n" + field["help"]
    nlines = label.count("\n") + 1
    h, w = size(nlines)
    if kind in ENTRY:
        init = "" if current is None else str(current)
        if kind == "password":
            init = ""
        widget = "--passwordbox" if kind == "password" else "--inputbox"
        code, out = whip([widget, label, str(h + 1), str(w), init], title)
    elif kind == "confirm":
        extra = [] if (current if current is not None else field.get("default", True)) else ["--defaultno"]
        code, out = whip([*extra, "--yesno", label, str(h), str(w)], title)
        if code == 255:
            raise Cancel
        return code == 0
    elif kind in {"select", "radio", "multiselect"}:
        opts = choices(field)
        if not opts:
            raise ValueError(f"field {field.get('id')}: {kind} needs choices")
        h, w = size(nlines + len(opts) + 1)
        listh = str(min(len(opts), max(1, h - nlines - 7)))
        args: list[str] = []
        if kind == "select":
            if current is not None:
                args += ["--default-item", str(current)]
            args += ["--menu", label, str(h), str(w), listh]
            for c in opts:
                args += [str(c["value"]), str(c.get("label") or c["value"])]
        else:
            chosen = current if current is not None else field.get("default")
            chosen = set(chosen if isinstance(chosen, list) else [chosen] if chosen is not None else [])
            args += ["--separate-output"] if kind == "multiselect" else []
            args += ["--checklist" if kind == "multiselect" else "--radiolist", label, str(h), str(w), listh]
            for c in opts:
                args += [str(c["value"]), str(c.get("label") or c["value"]), "ON" if c["value"] in chosen else "OFF"]
        code, out = whip(args, title)
        if code != 0:
            raise Cancel
        if kind == "multiselect":
            return [line.strip().strip('"') for line in out.splitlines() if line.strip()]
        return out.strip().strip('"')
    elif kind == "message":
        whip(["--msgbox", label, str(h), str(w)], title)
        return None
    elif kind == "document":
        with tempfile.NamedTemporaryFile("w", delete=False, suffix=".txt") as doc:
            doc.write(field.get("content", ""))
        try:
            rows = shutil.get_terminal_size((100, 30)).lines - 2
            whip(["--scrolltext", "--textbox", doc.name, str(rows), str(w)], label)
        finally:
            os.unlink(doc.name)
        return None
    else:
        raise ValueError(f"field {field.get('id')}: unknown kind {kind}")
    if code != 0:
        raise Cancel
    return out


def check(field: dict, value):
    """None when valid, else the message."""
    kind = field.get("kind", "text")
    if kind not in ENTRY:
        if kind == "multiselect" and field.get("required") and not value:
            return "pick at least one"
        return None
    if value == "" and field.get("default") is not None and kind != "password":
        return None
    if value == "":
        return "a value is required" if field.get("required", True) else None
    if kind == "number":
        try:
            float(value)
        except ValueError:
            return "a number is required"
    pattern = field.get("pattern")
    if pattern and not re.fullmatch(pattern, value):
        return field.get("pattern_hint") or f"must match {pattern}"
    return None


def coerce(field: dict, value):
    kind = field.get("kind", "text")
    if kind in ENTRY and value == "" and field.get("default") is not None and kind != "password":
        value = str(field["default"])
    if kind == "number" and value != "":
        number = float(value)
        return int(number) if number.is_integer() else number
    return value


def fill(field: dict, title: str, current):
    while True:
        raw = ask(field, title, current)
        problem = check(field, raw)
        if problem is None:
            return coerce(field, raw)
        h, w = size(2)
        whip(["--msgbox", f"{field.get('label') or field['id']}\n\n{problem}", str(h), str(w)], title)
        current = raw


def shown(field: dict, value) -> str:
    if field.get("kind") == "password":
        return "•" * 8 if value else "(empty)"
    if isinstance(value, bool):
        return "yes" if value else "no"
    if isinstance(value, list):
        return ", ".join(value) or "(none)"
    return str(value) if value not in (None, "") else "(empty)"


def active(step: dict, values: dict) -> bool:
    """A step's `when` gate: {field, equals} or {field, in}."""
    gate = step.get("when")
    if not gate:
        return True
    value = values.get(gate.get("field"))
    if "equals" in gate:
        return value == gate["equals"]
    if "in" in gate:
        return value in gate["in"] or (isinstance(value, list) and bool(set(value) & set(gate["in"])))
    return bool(value)


def review(step: dict, values: dict, title: str, first: bool, last: bool) -> str | None:
    """'next', 'back', a field id to edit, or None for cancel."""
    edit = [f for f in step["fields"] if f.get("kind", "text") not in DISPLAY]
    if not edit and first:
        return "next"
    rows = [("next", "» Submit" if last else "» Next")]
    rows += [] if first else [("back", "« Back")]
    rows += [
        (f["id"], f"{(f.get('label') or f['id']).splitlines()[0][:40]}: {shown(f, values.get(f['id']))}") for f in edit
    ]
    h, w = size(len(rows) + 2)
    args = ["--ok-button", "Select", "--cancel-button", "Cancel", "--default-item", "next", "--notags"]
    args += ["--menu", "Review your answers — pick one to change it", str(h), str(w), str(min(len(rows), h - 7))]
    for tag, item in rows:
        args += [tag, item]
    code, out = whip(args, title)
    return out.strip() if code == 0 else None


def run_step(step: dict, values: dict, title: str, revisit: bool) -> None:
    if step.get("intro") and not revisit:
        h, w = size(step["intro"].count("\n") + 1)
        whip(["--msgbox", step["intro"], str(h), str(w)], title)
    for field in step["fields"]:
        kind = field.get("kind", "text")
        if revisit and kind in DISPLAY:
            continue
        if revisit and field["id"] in values:
            continue
        seed = None if kind == "password" else values.get(field["id"], field.get("default"))
        value = fill(field, title, seed)
        if kind not in DISPLAY:
            values[field["id"]] = value


def main() -> int:
    spec = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    base = spec.get("title") or "Hermes"
    steps = spec.get("steps") or [{"fields": spec["fields"]}]
    values: dict = {}
    seen: set[int] = set()
    history: list[int] = []
    try:
        i = 0
        while i < len(steps):
            step = steps[i]
            if not active(step, values):
                i += 1
                continue
            live = [n for n, s in enumerate(steps) if n >= i and active(s, values)]
            count = len(history) + len(live)
            title = (
                base
                if len(steps) == 1
                else f"{base} · {len(history) + 1}/{count} · {step.get('title') or step.get('id', '')}"
            )
            run_step(step, values, title, i in seen)
            seen.add(i)
            last = len(live) == 1
            while True:
                if not spec.get("review", True) and not step.get("review"):
                    pick = "next"
                else:
                    pick = review(step, values, title, not history, last)
                if pick is None:
                    raise Cancel
                if pick in ("next", "back"):
                    break
                field = next(f for f in step["fields"] if f["id"] == pick)
                values[pick] = fill(field, title, None if field.get("kind") == "password" else values.get(pick))
            if pick == "back":
                i = history.pop()
                continue
            history.append(i)
            i += 1
    except Cancel:
        return 1
    live_ids = {f["id"] for s in steps if active(s, values) for f in s["fields"]}
    values = {k: v for k, v in values.items() if k in live_ids}
    fd = os.open(sys.argv[2], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as out:
        json.dump(values, out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
