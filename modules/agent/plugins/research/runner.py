"""The research runner: the curses TUI that watches the pipeline.

    runner.py <spec.json> <progress.jsonl> <result.json>

The spec carries the question and the sources, the progress file is the
JSONL channel the pipeline writes, the result file carries the answer.
"""

from __future__ import annotations

import curses
import json
import os
import sys
import time

STAGES = [
    ("recall", "recall the operator's tool preference"),
    ("fetch", "fetch the sources"),
    ("transform", "transform the sources into documents"),
    ("retain", "retain the documents in the bank"),
    ("reflect", "reflect over the bank"),
]
GLYPH = {"start": "▶", "done": "✔", "error": "✖", "skip": "–"}


def read_jsonl(path: str) -> list[dict]:
    rows = []
    try:
        with open(path, "r", encoding="utf-8") as handle:
            for line in handle:
                line = line.strip()
                if not line:
                    continue
                try:
                    rows.append(json.loads(line))
                except json.JSONDecodeError:
                    continue
    except OSError:
        pass
    return rows


def wrap(text: str, width: int) -> list[str]:
    out, current = [], ""
    for word in text.split():
        if current and len(current) + 1 + len(word) > width:
            out.append(current)
            current = word
        else:
            current = f"{current} {word}".strip()
    if current:
        out.append(current)
    return out


def draw(screen, spec: dict, rows: list[dict]) -> None:
    screen.erase()
    height, width = screen.getmaxyx()
    y = 0
    try:
        screen.addnstr(y, 0, "  RESEARCH", width - 1, curses.A_REVERSE)
    except curses.error:
        pass
    y += 2
    for line in wrap(spec.get("question", ""), width - 4)[:2]:
        try:
            screen.addnstr(y, 2, line, width - 3, curses.A_BOLD)
        except curses.error:
            pass
        y += 1
    y += 1

    state: dict[str, dict] = {}
    for row in rows:
        stage = row.get("stage") or ""
        state[stage] = {"status": row.get("status", "start"), "detail": row.get("detail", "")}

    for stage, label in STAGES:
        info = state.get(stage, {"status": "", "detail": ""})
        glyph = GLYPH.get(info["status"], " ")
        try:
            screen.addnstr(y, 2, f"{glyph} {label}", 30,
                           curses.A_BOLD if info["status"] == "done" else 0)
        except curses.error:
            pass
        if info["detail"]:
            for line in wrap(info["detail"], width - 36)[:1]:
                try:
                    screen.addnstr(y, 34, line, width - 35)
                except curses.error:
                    pass
        y += 1

    sources = [r for r in rows if r.get("stage") == "fetch" and r.get("url")]
    if sources:
        y += 1
        for row in sources[-6:]:
            glyph = GLYPH.get(row.get("status", "start"), " ")
            try:
                screen.addnstr(y, 2, f"{glyph} {row.get('url', '')[:width - 8]}", width - 3)
            except curses.error:
                pass
            y += 1

    answer = ""
    for row in rows:
        if row.get("stage") == "reflect" and row.get("answer"):
            answer = row["answer"]
    if answer and y < height - 6:
        y += 1
        try:
            screen.addnstr(y, 2, "ANSWER", width - 1, curses.A_REVERSE)
        except curses.error:
            pass
        y += 1
        for line in wrap(answer, width - 6)[: max(0, height - y - 3)]:
            try:
                screen.addnstr(y, 3, line, width - 4)
            except curses.error:
                pass
            y += 1

    done = any(r.get("stage") == "done" for r in rows)
    try:
        screen.addnstr(height - 1, 0, " Enter / q — close " if done else " working… ", width - 1,
                       curses.A_REVERSE)
    except curses.error:
        pass
    screen.noutrefresh()
    curses.doupdate()


def main(screen, spec_path: str, progress_path: str, result_path: str) -> int:
    curses.curs_set(0)
    screen.timeout(300)
    with open(spec_path, encoding="utf-8") as handle:
        spec = json.load(handle)
    started = time.time()
    rows: list[dict] = []
    while True:
        rows = read_jsonl(progress_path)
        draw(screen, spec, rows)
        done = any(r.get("stage") == "done" for r in rows)
        key = screen.getch()
        if done:
            if key in (10, 13, ord("q"), 27):
                break
            continue
        if key == ord("q"):
            break
        time.sleep(0.2)
    answer = ""
    for row in rows:
        if row.get("stage") == "reflect" and row.get("answer"):
            answer = row["answer"]
    with open(result_path, "w", encoding="utf-8") as out:
        json.dump({"answer": answer, "seconds": round(time.time() - started, 1)}, out)
    return 0


def run(spec_path: str, progress_path: str, result_path: str) -> int:
    return curses.wrapper(main, spec_path, progress_path, result_path)


if __name__ == "__main__":
    sys.exit(run(sys.argv[1], sys.argv[2], sys.argv[3]))
