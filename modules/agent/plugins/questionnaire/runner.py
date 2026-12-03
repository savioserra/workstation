"""questionnaire popup body: drive a form spec through full-screen curses views, write the result.

usage: runner.py <spec.json> <result.json>
spec: {title, review, fields} or {title, review, steps: [{id, title, intro, when, fields}]}

| Field kind | View | Value |
| --- | --- | --- |
| text | entry, word-wrapped as it is typed | string |
| password | entry, masked | string, routed to a secret file by the plugin |
| number | entry, numeric check | int or float |
| confirm | list: Yes, No | bool |
| select, radio | list, one pick | one choice value |
| multiselect | list, Space toggles | list of choice values |
| message | text | none (display only) |
| document | scrollable text | none (display only) |

| Screen | Body | Buttons |
| --- | --- | --- |
| a field | the question and its input | <Back> (the previous question or step), <Next>, <Cancel> |
| a step's review | the answers as a label/value table; Enter on an answer changes it | <Back>, <Next> or <Submit>, <Cancel> |
| <Cancel> or Esc | a discard confirmation | <Keep going> (focused), <Discard> |

| Key | Action |
| --- | --- |
| Tab, Shift-Tab | the input, then each button |
| Left, Right | between buttons |
| Enter | Next from the input; the focused button |
| Esc | cancel, after the confirmation |

Every view draws in newt's palette: blue root, light window, red focus.

exit: 0 submitted, 1 cancelled
"""

import json
import os
import re
import shutil
import sys
import textwrap
from pathlib import Path

ENTRY = {"text", "password", "number"}
DISPLAY = {"message", "document"}
LISTS = {"select", "radio", "multiselect"}

PAIRS = {
    1: ("WHITE", "BLUE"),  # root
    2: ("BLACK", "WHITE"),  # window
    3: ("RED", "WHITE"),  # title
    4: ("WHITE", "BLUE"),  # entry
    5: ("WHITE", "RED"),  # focused button, highlighted row
    7: ("BLACK", "BLACK"),  # shadow
}


class Cancel(Exception):
    pass


class Back(Exception):
    pass


def size(need: int = 0) -> int:
    """Dialog width: 100 columns, wider when `need` asks, within the terminal."""
    cols = shutil.get_terminal_size((100, 30)).columns
    return max(30, min(cols - 4, max(100, need)))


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


def is_enter(c, k) -> bool:
    return k in ("\n", "\r") or k == c.KEY_ENTER


def palette(c) -> None:
    c.set_escdelay(25)
    if c.has_colors():
        for pair, (fg, bg) in PAIRS.items():
            c.init_pair(pair, getattr(c, f"COLOR_{fg}"), getattr(c, f"COLOR_{bg}"))


def frame(c, scr, bh: int, bw: int, title: str):
    """The root background, a shadow and a titled window centered on it."""
    height, width = scr.getmaxyx()
    bh, bw = min(bh, height), min(bw, width)
    y, x = max(0, (height - bh) // 2), max(0, (width - bw) // 2)
    scr.bkgd(" ", c.color_pair(1))
    scr.erase()
    for dy in range(1, bh):
        try:
            scr.addstr(y + dy, x + bw, "  ", c.color_pair(7))
        except c.error:
            pass
    try:
        scr.addstr(y + bh, x + 2, " " * bw, c.color_pair(7))
    except c.error:
        pass
    scr.noutrefresh()
    win = c.newwin(bh, bw, y, x)
    win.bkgd(" ", c.color_pair(2))
    win.box()
    name = clip(f" {title} ", bw - 6)
    tx = max(1, (bw - len(name) - 2) // 2)
    win.addch(0, tx, c.ACS_RTEE)
    win.addstr(0, tx + 1, name, c.color_pair(3))
    win.addch(0, tx + 1 + len(name), c.ACS_LTEE)
    win.keypad(True)
    return win


def screen(view):
    """Run a view full screen: its (action, value)."""
    import curses
    import locale

    locale.setlocale(locale.LC_ALL, "")
    return curses.wrapper(view.run)


def nav(back_ok: bool, next_label: str = "<Next>") -> list[tuple[str, str]]:
    return [*([("back", "<Back>")] if back_ok else []), ("next", next_label), ("cancel", "<Cancel>")]


class View:
    """A titled window: wrapped body text, an optional input block, a button row.

    Subclasses with an input set `content` and implement `content_height`, `draw_content`,
    `content_key` (an action, `_buttons` to hand focus to the buttons, or None) and `value`.
    """

    content = False
    typing = False

    def __init__(self, title: str, body: str, buttons: list[tuple[str, str]], width: int, focus=None, esc="cancel"):
        self.title = title
        self.body = body.splitlines() if body else []
        self.buttons = buttons
        self.width = width
        self.esc = esc
        default = next((n for n, (a, _) in enumerate(buttons) if a == "next"), 0)
        self.focus = 1 + focus if focus is not None else (0 if self.content else 1 + default)
        self.cursor: tuple[int, int] | None = None

    def content_height(self, room: int, ew: int) -> int:
        return 0

    def draw_content(self, c, win, top: int, ew: int, height: int, focused: bool) -> None:
        pass

    def content_key(self, c, k, win) -> str | None:
        return None

    def value(self) -> object:
        return None

    def draw(self, c, scr):
        height, width = scr.getmaxyx()
        bw = max(30, min(self.width, width - 2))
        ew = bw - 4
        fixed = 5 + len(self.body) + (1 if self.body and self.content else 0)
        ch = self.content_height(max(1, height - 2 - fixed), ew) if self.content else 0
        win = frame(c, scr, fixed + ch, bw, self.title)
        y = 1
        for line in self.body:
            win.addstr(y, 2, line[:ew])
            y += 1
        if self.content:
            y += 1 if self.body else 0
            self.cursor = None
            self.draw_content(c, win, y, ew, ch, self.focus == 0)
            y += ch
        for n, (_, label) in enumerate(self.buttons):
            cx = (2 * n + 1) * bw // (2 * len(self.buttons))
            win.addstr(y + 1, max(1, cx - len(label) // 2), label, c.color_pair(5 if self.focus == n + 1 else 2))
        if self.focus == 0 and self.cursor:
            c.curs_set(1)
            win.move(*self.cursor)
        else:
            c.curs_set(0)
        win.noutrefresh()
        c.doupdate()
        return win

    def key(self, c, k, win):
        n = len(self.buttons)
        if k == "\x1b":
            return self.esc
        if k in ("\t", c.KEY_BTAB):
            self.focus = (self.focus + (1 if k == "\t" else -1)) % (n + 1)
            if self.focus == 0 and not self.content:
                self.focus = 1 if k == "\t" else n
            return None
        if self.focus == 0:
            return self.content_key(c, k, win)
        if k == c.KEY_LEFT:
            self.focus = 1 + (self.focus - 2) % n
        elif k == c.KEY_RIGHT:
            self.focus = 1 + self.focus % n
        elif k == c.KEY_UP and self.content:
            self.focus = 0
        elif is_enter(c, k):
            return self.buttons[self.focus - 1][0]
        elif self.content and self.typing and isinstance(k, str) and k.isprintable():
            self.focus = 0
            return self.content_key(c, k, win)
        return None

    def run(self, scr):
        import curses as c

        palette(c)
        while True:
            win = self.draw(c, scr)
            action = self.key(c, win.get_wch(), win)
            if action == "_buttons":
                self.focus = 1 + next((n for n, (a, _) in enumerate(self.buttons) if a == "next"), 0)
            elif action is not None:
                return action, self.value()


class TextView(View):
    """Text entry: word-wrapped as it is typed (multi), or one masked or plain line."""

    content = True
    typing = True

    def __init__(self, title, body, text, width, buttons, multi=True, mask=False):
        super().__init__(title, body, buttons, width)
        self.text = " ".join(text.splitlines())
        self.pos = len(self.text)
        self.multi, self.mask = multi, mask
        self.rows = 3 if multi else 1
        self.top = 0
        self.ew = width - 4

    def spans(self) -> list[tuple[int, int]]:
        """Visual lines as (start, end) over the text: a break after the last space that fits."""
        out, start, n, w = [], 0, len(self.text), self.ew
        while n - start > w:
            cut = self.text.rfind(" ", start, start + w) if not self.mask else -1
            end = cut + 1 if cut >= start else start + w
            out.append((start, end))
            start = end
        out.append((start, n))
        return out

    def locate(self, spans) -> tuple[int, int]:
        for row, (s, e) in enumerate(spans):
            if self.pos < e or row == len(spans) - 1:
                col = self.pos - s
                return (row + 1, 0) if col >= self.ew else (row, col)
        return 0, 0

    def content_height(self, room, ew):
        self.ew = ew
        spans = self.spans()
        row, _ = self.locate(spans)
        if self.multi:
            self.rows = min(room, max(self.rows, max(len(spans), row + 1) + 1))
        return self.rows

    def draw_content(self, c, win, top, ew, height, focused):
        spans = self.spans()
        row, col = self.locate(spans)
        self.top = max(min(self.top, row), row - height + 1)
        for i in range(height):
            r = self.top + i
            seg = self.text[spans[r][0] : spans[r][1]] if r < len(spans) else ""
            seg = "•" * len(seg) if self.mask else seg
            win.addstr(top + i, 2, seg.ljust(ew)[:ew], c.color_pair(4))
        self.cursor = (top + row - self.top, 2 + col)

    def vertical(self, step: int) -> bool:
        spans = self.spans()
        row, col = self.locate(spans)
        target = min(row, len(spans) - 1) + step
        if not 0 <= target < len(spans):
            return False
        s, e = spans[target]
        self.pos = min(s + col, e if target == len(spans) - 1 else e - 1)
        return True

    def pasting(self, c, win) -> bool:
        """Input already queued behind an Enter: a paste, not a submit."""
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

    def content_key(self, c, k, win):
        t, i = self.text, self.pos
        if is_enter(c, k):
            if not (self.multi and self.pasting(c, win)):
                return "next"
            k = " "
        if isinstance(k, str) and k.isprintable():
            self.text, self.pos = t[:i] + k + t[i:], i + len(k)
        elif k in (c.KEY_BACKSPACE, "\x7f", "\x08"):
            if i:
                self.text, self.pos = t[: i - 1] + t[i:], i - 1
        elif k == c.KEY_DC:
            self.text = t[:i] + t[i + 1 :]
        elif k == c.KEY_LEFT:
            self.pos = max(0, i - 1)
        elif k == c.KEY_RIGHT:
            self.pos = min(len(t), i + 1)
        elif k in (c.KEY_HOME, "\x01"):
            self.pos = 0
        elif k in (c.KEY_END, "\x05"):
            self.pos = len(t)
        elif k == c.KEY_UP:
            self.vertical(-1)
        elif k == c.KEY_DOWN:
            if not self.vertical(1):
                return "_buttons"
        elif k == "\x15":
            self.text, self.pos = t[i:], 0
        elif k == "\x0b":
            self.text = t[:i]
        elif k == "\x17":
            j = t.rfind(" ", 0, len(t[:i].rstrip())) + 1
            self.text, self.pos = t[:j] + t[i:], j
        return None

    def value(self):
        return self.text if self.mask else self.text.strip()


class ListView(View):
    """Choices, one row each: single (Enter picks the highlighted row) or multi (Space toggles)."""

    content = True

    def __init__(self, title, body, opts, multi, chosen, width, buttons):
        super().__init__(title, body, buttons, width)
        self.opts, self.multi = opts, multi
        values = [o[0] for o in opts]
        self.picked: set[str] = set(chosen or []) if multi else set()
        self.chosen: str | None = chosen if not multi and chosen in values else None
        self.cur = values.index(self.chosen) if self.chosen is not None else 0
        self.top = 0
        self.h = 1

    def content_height(self, room, ew):
        self.h = min(len(self.opts), room)
        return self.h

    def draw_content(self, c, win, top, ew, height, focused):
        self.top = max(min(self.top, self.cur), self.cur - height + 1)
        for i in range(height):
            n = self.top + i
            value, label = self.opts[n]
            on = value in self.picked if self.multi else value == self.chosen
            mark = ("[x]" if on else "[ ]") if self.multi else ("(*)" if on else "( )")
            more = "↑" if i == 0 and self.top > 0 else "↓" if i == height - 1 and n < len(self.opts) - 1 else " "
            row = f" {mark} {clip(label, ew - 8)}".ljust(ew - 1) + more
            win.addstr(top + i, 2, row[:ew], c.color_pair(5 if focused and n == self.cur else 2))

    def content_key(self, c, k, win):
        value = self.opts[self.cur][0]
        if k == c.KEY_UP:
            self.cur = max(0, self.cur - 1)
        elif k == c.KEY_DOWN:
            if self.cur == len(self.opts) - 1:
                return "_buttons"
            self.cur += 1
        elif k == c.KEY_PPAGE:
            self.cur = max(0, self.cur - self.h)
        elif k == c.KEY_NPAGE:
            self.cur = min(len(self.opts) - 1, self.cur + self.h)
        elif k == c.KEY_HOME:
            self.cur = 0
        elif k == c.KEY_END:
            self.cur = len(self.opts) - 1
        elif k == " ":
            if self.multi:
                self.picked ^= {value}
            else:
                self.chosen = value
        elif is_enter(c, k):
            if not self.multi:
                self.chosen = value
            return "next"
        return None

    def value(self):
        if self.multi:
            return [v for v, _ in self.opts if v in self.picked]
        return self.chosen if self.chosen is not None else self.opts[self.cur][0]


class PagerView(View):
    """Scrollable text; Enter moves on."""

    content = True

    def __init__(self, title, body, text, width, buttons):
        super().__init__(title, body, buttons, width)
        self.text = text
        self.lines: list[str] = []
        self.top = 0
        self.h = 1

    def content_height(self, room, ew):
        self.lines = wrap(self.text, ew - 2).splitlines()
        self.h = min(len(self.lines), room)
        return self.h

    def draw_content(self, c, win, top, ew, height, focused):
        self.top = max(0, min(self.top, len(self.lines) - height))
        for i in range(height):
            n = self.top + i
            more = "↑" if i == 0 and self.top > 0 else "↓" if i == height - 1 and n < len(self.lines) - 1 else " "
            win.addstr(top + i, 2, (self.lines[n].ljust(ew - 1) + more)[:ew])

    def content_key(self, c, k, win):
        last = max(0, len(self.lines) - self.h)
        if k == c.KEY_UP:
            self.top = max(0, self.top - 1)
        elif k == c.KEY_DOWN:
            if self.top >= last:
                return "_buttons"
            self.top += 1
        elif k == c.KEY_PPAGE:
            self.top = max(0, self.top - self.h)
        elif k in (c.KEY_NPAGE, " "):
            self.top = min(last, self.top + self.h)
        elif k == c.KEY_HOME:
            self.top = 0
        elif k == c.KEY_END:
            self.top = last
        elif is_enter(c, k):
            return "next"
        return None


class ReviewView(View):
    """A step's answers as a label/value table; Enter on an answer changes it."""

    content = True

    def __init__(self, title, rows, width, buttons):
        super().__init__(title, "Review your answers: Up selects one, Enter changes it", buttons, width)
        self.rows = rows
        self.sel = 0
        self.top = 0
        self.focus = 1 + next(n for n, (a, _) in enumerate(buttons) if a == "next")
        self.table: list[tuple[int, str]] = []

    def content_height(self, room, ew):
        lw = min(32, max((len(label) for _, label, _ in self.rows), default=0))
        vw = ew - lw - 3
        self.table = []
        for n, (_, label, value) in enumerate(self.rows):
            parts = textwrap.wrap(value, vw) or [""]
            if len(parts) > 3:
                parts = parts[:2] + [clip(" ".join(parts[2:]), vw)]
            for k, part in enumerate(parts):
                self.table.append((n, (clip(label, lw) if k == 0 else "").ljust(lw) + "   " + part))
        return max(1, min(len(self.table), room))

    def draw_content(self, c, win, top, ew, height, focused):
        span = [i for i, (n, _) in enumerate(self.table) if n == self.sel] or [0]
        self.top = max(min(self.top, span[0]), span[-1] - height + 1)
        for i in range(min(height, len(self.table))):
            n, text = self.table[self.top + i]
            win.addstr(top + i, 2, text.ljust(ew)[:ew], c.color_pair(5 if focused and n == self.sel else 2))

    def content_key(self, c, k, win):
        if k == c.KEY_UP:
            self.sel = max(0, self.sel - 1)
        elif k == c.KEY_DOWN:
            if self.sel >= len(self.rows) - 1:
                return "_buttons"
            self.sel += 1
        elif is_enter(c, k) and self.rows:
            return "edit"
        return None

    def key(self, c, k, win):
        if self.focus and k == c.KEY_UP and self.rows:
            self.focus, self.sel = 0, len(self.rows) - 1
            return None
        return super().key(c, k, win)

    def value(self):
        return self.rows[self.sel][0] if self.rows else None


def notice(text: str, title: str) -> None:
    w = size()
    screen(View(title, wrap(text, w - 4), [("ok", "<Ok>")], w, focus=0, esc="ok"))


def discard(title: str) -> bool:
    """True when the user confirms throwing the whole form away."""
    body = "Cancel the questionnaire?\n\nEvery answer so far is discarded."
    action, _ = screen(View(title, body, [("keep", "<Keep going>"), ("discard", "<Discard>")], 60, focus=0, esc="keep"))
    return action == "discard"


def choices(field: dict) -> list[tuple[str, str]]:
    return [
        (str(c["value"]), str(c.get("label") or c["value"])) if isinstance(c, dict) else (str(c), str(c))
        for c in field.get("choices", [])
    ]


def ask(field: dict, title: str, current, back_ok: bool):
    """One field screen; raises Back for <Back>, Cancel for <Cancel> or Esc."""
    kind = field.get("kind", "text")
    text = field.get("label") or field.get("id", "")
    if field.get("help"):
        text += "\n\n" + field["help"]
    if kind == "multiselect":
        text += "\n\nSpace toggles the highlighted row; Enter moves on."
    opts = choices(field) if kind in LISTS else []
    if kind in LISTS and not opts:
        raise ValueError(f"field {field.get('id')}: {kind} needs choices")
    w = size(max((len(label) for _, label in opts), default=0) + 14)
    body = wrap(text, w - 4)
    buttons = nav(back_ok)
    if kind in ENTRY:
        init = "" if current is None or kind == "password" else str(current)
        view = TextView(title, body, init, w, buttons, multi=kind == "text", mask=kind == "password")
    elif kind == "confirm":
        on = current if current is not None else field.get("default", True)
        view = ListView(title, body, [("yes", "Yes"), ("no", "No")], False, "yes" if on else "no", w, buttons)
    elif kind in LISTS:
        chosen = current if current is not None else field.get("default")
        if kind == "multiselect":
            chosen = chosen if isinstance(chosen, list) else [chosen] if chosen is not None else []
            chosen = [str(v) for v in chosen]
        else:
            chosen = None if chosen is None else str(chosen)
        view = ListView(title, body, opts, kind == "multiselect", chosen, w, buttons)
    elif kind == "message":
        view = View(title, body, buttons, w)
    elif kind == "document":
        view = PagerView(title, body, field.get("content", ""), w, buttons)
    else:
        raise ValueError(f"field {field.get('id')}: unknown kind {kind}")
    action, value = screen(view)
    if action == "back":
        raise Back
    if action == "cancel":
        raise Cancel
    if kind == "confirm":
        return value == "yes"
    return None if kind in DISPLAY else value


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


def fill(field: dict, title: str, current, back_ok: bool):
    """A valid answer for the field; Back propagates, Cancel asks before it does."""
    while True:
        try:
            raw = ask(field, title, current, back_ok)
        except Cancel:
            if discard(title):
                raise
            continue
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


def asked(field: dict) -> bool:
    return field.get("kind", "text") not in DISPLAY


def review(step: dict, values: dict, title: str, first: bool, last: bool) -> tuple[str, object]:
    """('next' | 'back' | 'cancel', None) or ('edit', field id)."""
    edit = [f for f in step["fields"] if asked(f)]
    if not edit and first:
        return "next", None
    rows = [(f["id"], (f.get("label") or f["id"]).splitlines()[0], shown(f, values.get(f["id"]))) for f in edit]
    return screen(ReviewView(title, rows, size(), nav(not first, "<Submit>" if last else "<Next>")))


def run_step(step: dict, values: dict, title: str, revisit: bool, back_ok: bool) -> bool:
    """Ask the step's fields in order; False when <Back> leaves its first question."""
    if step.get("intro") and not revisit:
        notice(step["intro"], title)
    fields = step["fields"]
    skipping = revisit
    k = 0
    while k < len(fields):
        field = fields[k]
        if skipping and (not asked(field) or field["id"] in values):
            k += 1
            continue
        seed = None if field.get("kind") == "password" else values.get(field["id"], field.get("default"))
        try:
            value = fill(field, title, seed, back_ok or any(asked(f) for f in fields[:k]))
        except Back:
            skipping = False
            k -= 1
            while k >= 0 and not asked(fields[k]):
                k -= 1
            if k < 0:
                return False
            continue
        if asked(field):
            values[field["id"]] = value
        k += 1
    return True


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
            if not run_step(step, values, title, i in seen, bool(history)):
                i = history.pop()
                continue
            seen.add(i)
            last = len(live) == 1
            while True:
                if not spec.get("review", True) and not step.get("review"):
                    pick, target = "next", None
                else:
                    pick, target = review(step, values, title, not history, last)
                if pick == "cancel":
                    if discard(title):
                        raise Cancel
                    continue
                if pick in ("next", "back"):
                    break
                field = next(f for f in step["fields"] if f["id"] == target)
                try:
                    current = None if field.get("kind") == "password" else values.get(target)
                    values[target] = fill(field, title, current, True)
                except Back:
                    pass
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
