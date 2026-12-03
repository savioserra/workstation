"""questionnaire popup body: drive whiptail through a form spec, write the result.

usage: runner.py <spec.json> <result.json>
spec: {title, review, fields} or {title, review, steps: [{id, title, intro, when, fields}]}

| Field kind | Widget | Value |
| --- | --- | --- |
| text | word-wrapping entry (curses, whiptail colors) | string |
| password | whiptail --passwordbox | string, routed to a secret file by the plugin |
| number | whiptail --inputbox, numeric check | int or float |
| confirm | whiptail --yesno | bool |
| select | whiptail --menu | one choice value |
| radio | whiptail --radiolist | one choice value |
| multiselect | whiptail --checklist | list of choice values |
| message | whiptail --msgbox | none (display only) |
| document | whiptail --textbox | none (display only, scrollable) |

Labels, help and documents arrive pre-wrapped to the dialog width; list items and review rows
are clipped to it.

exit: 0 submitted, 1 cancelled
"""

import json
import os
import re
import shutil
import sys
import tempfile
import textwrap
from pathlib import Path

WHIPTAIL = "@whiptail@"
if WHIPTAIL.startswith("@"):
    WHIPTAIL = shutil.which("whiptail") or "whiptail"

ENTRY = {"text", "password", "number"}
DISPLAY = {"message", "document"}
LISTS = {"select", "radio", "multiselect"}


class Cancel(Exception):
    pass


def size(lines: int = 0, need: int = 0) -> tuple[int, int]:
    """Dialog height for `lines` of content; width 100 columns, wider when `need` asks, within the terminal."""
    cols, rows = shutil.get_terminal_size((100, 30))
    return min(rows - 2, max(8, lines + 7)), max(20, min(cols - 4, max(100, need)))


def wrap(text: str, width: int) -> str:
    """Every line word-wrapped to `width`; blank lines and leading indents kept."""
    out: list[str] = []
    for line in text.splitlines() or [""]:
        indent = line[: len(line) - len(line.lstrip())]
        out += textwrap.wrap(line, max(10, width), subsequent_indent=indent, break_on_hyphens=False) or [""]
    return "\n".join(out)


def clip(text: str, width: int) -> str:
    width = max(8, width)
    return text if len(text) <= width else text[: width - 1] + "…"


def notice(text: str, title: str) -> None:
    _, w = size()
    text = wrap(text, w - 6)
    h, w = size(text.count("\n") + 1)
    whip(["--msgbox", text, str(h), str(w)], title)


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
    text = field.get("label") or field.get("id", "")
    if field.get("help"):
        text += "\n\n" + field["help"]
    opts = choices(field) if kind in LISTS else []
    if kind in LISTS and not opts:
        raise ValueError(f"field {field.get('id')}: {kind} needs choices")
    tagw = max((len(str(c["value"])) for c in opts), default=0)
    room = max((len(str(c.get("label") or c["value"])) for c in opts), default=0) + tagw + 16
    _, w = size(need=room)
    label = wrap(text, w - 6)
    nlines = label.count("\n") + 1
    h, w = size(nlines + (len(opts) + 1 if opts else 0), room)
    if kind == "text":
        code, out = textarea(label, title, "" if current is None else str(current), w)
    elif kind in ENTRY:
        init = "" if current is None or kind == "password" else str(current)
        widget = "--passwordbox" if kind == "password" else "--inputbox"
        code, out = whip([widget, label, str(h + 1), str(w), init], title)
    elif kind == "confirm":
        extra = [] if (current if current is not None else field.get("default", True)) else ["--defaultno"]
        code, out = whip([*extra, "--yesno", label, str(h), str(w)], title)
        if code == 255:
            raise Cancel
        return code == 0
    elif kind in LISTS:
        listh = str(min(len(opts), max(1, h - nlines - 7)))

        def item(c: dict) -> str:
            return clip(str(c.get("label") or c["value"]), w - tagw - 16)

        args: list[str] = []
        if kind == "select":
            if current is not None:
                args += ["--default-item", str(current)]
            args += ["--menu", label, str(h), str(w), listh]
            for c in opts:
                args += [str(c["value"]), item(c)]
        else:
            chosen = current if current is not None else field.get("default")
            chosen = set(chosen if isinstance(chosen, list) else [chosen] if chosen is not None else [])
            args += ["--separate-output"] if kind == "multiselect" else []
            args += ["--checklist" if kind == "multiselect" else "--radiolist", label, str(h), str(w), listh]
            for c in opts:
                args += [str(c["value"]), item(c), "ON" if c["value"] in chosen else "OFF"]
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
            doc.write(wrap(field.get("content", ""), w - 8))
        try:
            rows = shutil.get_terminal_size((100, 30)).lines - 2
            whip(["--scrolltext", "--textbox", doc.name, str(rows), str(w)], clip(text.splitlines()[0], w - 8))
        finally:
            os.unlink(doc.name)
        return None
    else:
        raise ValueError(f"field {field.get('id')}: unknown kind {kind}")
    if code != 0:
        raise Cancel
    return out


class TextArea:
    """Text entry that word-wraps as it is typed, in whiptail's colors.

    | Key | Action |
    | --- | --- |
    | Enter | Ok; on <Cancel>: cancel |
    | Esc | cancel |
    | Tab, Shift-Tab | entry, <Ok>, <Cancel> |
    | arrows, Home, End, Ctrl-A, Ctrl-E | move |
    | Backspace, Delete, Ctrl-U, Ctrl-K, Ctrl-W | delete |
    """

    def __init__(self, curses, label: str, title: str, text: str, width: int):
        self.c = curses
        self.label = label.splitlines()
        self.title = title
        self.text = " ".join(text.splitlines())
        self.cursor = len(self.text)
        self.width = width
        self.focus = 0
        self.top = 0
        self.rows = 3
        self.ew = width - 4
        self.code = 1

    def spans(self) -> list[tuple[int, int]]:
        """Visual lines as (start, end) over the text: a break after the last space that fits."""
        out, start, n, w = [], 0, len(self.text), self.ew
        while n - start > w:
            cut = self.text.rfind(" ", start, start + w)
            end = cut + 1 if cut >= start else start + w
            out.append((start, end))
            start = end
        out.append((start, n))
        return out

    def locate(self, spans: list[tuple[int, int]]) -> tuple[int, int]:
        for row, (s, e) in enumerate(spans):
            if self.cursor < e or row == len(spans) - 1:
                col = self.cursor - s
                return (row + 1, 0) if col >= self.ew else (row, col)
        return 0, 0

    def vertical(self, step: int) -> None:
        spans = self.spans()
        row, col = self.locate(spans)
        target = min(row, len(spans) - 1) + step if row >= len(spans) else row + step
        if 0 <= target < len(spans):
            s, e = spans[target]
            self.cursor = min(s + col, e if target == len(spans) - 1 else e - 1)

    def draw(self, scr):
        c = self.c
        height, width = scr.getmaxyx()
        bw = max(20, min(self.width, width - 2))
        self.ew = bw - 4
        spans = self.spans()
        row, col = self.locate(spans)
        room = max(1, height - 2 - len(self.label) - 6)
        self.rows = min(room, max(self.rows, max(len(spans), row + 1) + 1))
        self.top = min(self.top, row)
        self.top = max(self.top, row - self.rows + 1)
        bh = len(self.label) + self.rows + 6
        y, x = max(0, (height - bh) // 2), max(0, (width - bw) // 2)
        scr.bkgd(" ", c.color_pair(1))
        scr.erase()
        for dy in range(1, bh + 1):
            try:
                scr.addstr(y + dy, x + bw, "  " if dy < bh else "", c.color_pair(7))
            except c.error:
                pass
        try:
            scr.addstr(y + bh, x + 2, " " * bw, c.color_pair(7))
        except c.error:
            pass
        win = c.newwin(bh, bw, y, x)
        win.bkgd(" ", c.color_pair(2))
        win.box()
        name = clip(f" {self.title} ", bw - 6)
        tx = max(1, (bw - len(name) - 2) // 2)
        win.addch(0, tx, c.ACS_RTEE)
        win.addstr(0, tx + 1, name, c.color_pair(3))
        win.addch(0, tx + 1 + len(name), c.ACS_LTEE)
        for i, line in enumerate(self.label):
            win.addstr(1 + i, 2, line[: bw - 4])
        top = 2 + len(self.label)
        for i in range(self.rows):
            r = self.top + i
            seg = self.text[spans[r][0] : spans[r][1]] if r < len(spans) else ""
            win.addstr(top + i, 2, seg.ljust(self.ew)[: self.ew], c.color_pair(4))
        for n, (button, cx) in enumerate((("<Ok>", bw // 4), ("<Cancel>", 3 * bw // 4))):
            win.addstr(top + self.rows + 1, cx - len(button) // 2, button, c.color_pair(5 if self.focus == n + 1 else 2))
        scr.noutrefresh()
        c.curs_set(1 if self.focus == 0 else 0)
        win.move(top + row - self.top, 2 + col) if self.focus == 0 else win.move(bh - 1, bw - 1)
        win.noutrefresh()
        c.doupdate()
        win.keypad(True)
        return win

    def pasting(self, win) -> bool:
        """Input already queued behind an Enter: a paste, not a submit."""
        c = self.c
        win.nodelay(True)
        try:
            queued = win.get_wch()
        except c.error:
            queued = None
        finally:
            win.nodelay(False)
        if queued is None:
            return False
        c.unget_wch(queued) if isinstance(queued, str) else c.ungetch(queued)
        return True

    def key(self, k, win) -> bool:
        """Apply one key; True when the dialog closes."""
        c, t, i = self.c, self.text, self.cursor
        if k in ("\n", "\r") or k == c.KEY_ENTER:
            if self.focus == 0 and self.pasting(win):
                k = " "
            else:
                self.code = 1 if self.focus == 2 else 0
                return True
        if k == "\x1b":
            self.code = 1
            return True
        if k == "\t":
            self.focus = (self.focus + 1) % 3
        elif k == c.KEY_BTAB:
            self.focus = (self.focus - 1) % 3
        elif self.focus and k in (c.KEY_LEFT, c.KEY_RIGHT):
            self.focus = 1 if self.focus == 2 else 2
        elif self.focus and k == c.KEY_UP:
            self.focus = 0
        elif isinstance(k, str) and k.isprintable():
            self.focus = 0
            self.text, self.cursor = t[:i] + k + t[i:], i + len(k)
        elif self.focus:
            pass
        elif k in (c.KEY_BACKSPACE, "\x7f", "\x08"):
            if i:
                self.text, self.cursor = t[: i - 1] + t[i:], i - 1
        elif k == c.KEY_DC:
            self.text = t[:i] + t[i + 1 :]
        elif k == c.KEY_LEFT:
            self.cursor = max(0, i - 1)
        elif k == c.KEY_RIGHT:
            self.cursor = min(len(t), i + 1)
        elif k in (c.KEY_HOME, "\x01"):
            self.cursor = 0
        elif k in (c.KEY_END, "\x05"):
            self.cursor = len(t)
        elif k == c.KEY_UP:
            self.vertical(-1)
        elif k == c.KEY_DOWN:
            self.vertical(1)
        elif k == "\x15":
            self.text, self.cursor = t[i:], 0
        elif k == "\x0b":
            self.text = t[:i]
        elif k == "\x17":
            j = t.rfind(" ", 0, len(t[:i].rstrip())) + 1
            self.text, self.cursor = t[:j] + t[i:], j
        return False

    def run(self, scr) -> None:
        c = self.c
        c.set_escdelay(25)
        if c.has_colors():
            for pair, (fg, bg) in {
                1: (c.COLOR_WHITE, c.COLOR_BLUE),
                2: (c.COLOR_BLACK, c.COLOR_WHITE),
                3: (c.COLOR_RED, c.COLOR_WHITE),
                4: (c.COLOR_WHITE, c.COLOR_BLUE),
                5: (c.COLOR_WHITE, c.COLOR_RED),
                7: (c.COLOR_BLACK, c.COLOR_BLACK),
            }.items():
                c.init_pair(pair, fg, bg)
        while True:
            win = self.draw(scr)
            if self.key(win.get_wch(), win):
                return


def textarea(label: str, title: str, init: str, width: int) -> tuple[int, str]:
    import curses
    import locale

    locale.setlocale(locale.LC_ALL, "")
    area = TextArea(curses, label, title, init, width)
    curses.wrapper(area.run)
    return area.code, area.text.strip()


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
        notice(f"{field.get('label') or field['id']}\n\n{problem}", title)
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
    rows = [(tag, clip(item, w - 12)) for tag, item in rows]
    args = ["--ok-button", "Select", "--cancel-button", "Cancel", "--default-item", "next", "--notags"]
    args += ["--menu", "Review your answers — pick one to change it", str(h), str(w), str(min(len(rows), h - 7))]
    for tag, item in rows:
        args += [tag, item]
    code, out = whip(args, title)
    return out.strip() if code == 0 else None


def run_step(step: dict, values: dict, title: str, revisit: bool) -> None:
    if step.get("intro") and not revisit:
        notice(step["intro"], title)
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
