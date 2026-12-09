"""The research plugin: `/research <question> [--url <url> ...]`.

The pipeline, in the background, watched by a full-screen tmux popup:

    recall   Hindsight: which tools does the operator use to fetch sources?
    fetch    the sources, with that tool (the agent's own web tools)
    transform  text -> documents
    retain   the documents into the bank
    reflect  the answer over the bank

The handler runs in the GATEWAY: it has no TMUX env, so the popup's client
and pane are resolved at call time from the tmux server.

The Hindsight wiring: the rendered config file (``~/.hermes/research.json``)
carries the address, the tenant and the bank; the tenant secret comes from
the environment (never from the file, never from the transcript).
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
from hindsight_client import Hindsight, mint  # noqa: E402

TMUX = "@tmux@"
PYTHON = "@python@"
USER_AGENT = "hermes-research/1.0 (+https://hermes-agent.nousresearch.com)"
SECRET_ENV = "HINDSIGHT_TENANT_SECRET"

SCHEMA = {
    "name": "research",
    "description": "Research a question: fetch the sources, remember them in Hindsight, reflect over them.",
    "parameters": {
        "type": "object",
        "properties": {
            "question": {"type": "string", "description": "What to find out"},
            "url": {"type": "array", "items": {"type": "string"}, "description": "The sources to fetch"},
            "bank": {"type": "string", "description": "The Hindsight bank"},
            "tool": {"type": "string", "description": "Override the remembered fetch tool"},
            "budget": {"type": "string", "description": "The reflect budget: low, mid, high"},
        },
        "required": ["question"],
    },
}


def _secret_from_file(path: str) -> str:
    """A KEY=VALUE file (the secrets domain's env file): the tenant secret."""
    try:
        with open(path, "r", encoding="utf-8") as handle:
            for line in handle:
                line = line.strip()
                for key in (SECRET_ENV, "HINDSIGHT_TENANT_SECRET", "tenant_secret"):
                    if line.startswith(key + "="):
                        return line.split("=", 1)[1].strip().strip("\"'")
    except OSError:
        return ""
    return ""


def _config() -> dict:
    """The Hindsight wiring: the rendered file first, the environment over it."""
    home = Path(os.environ.get("HERMES_HOME") or Path.home() / ".hermes")
    data = {}
    path = home / "research.json"
    if path.exists():
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            data = {}
    for key in ("api", "tenant", "bank"):
        env = os.environ.get(f"HINDSIGHT_{key.upper()}")
        if env:
            data[key] = env
    secret = os.environ.get(SECRET_ENV, "")
    if not secret and data.get("secret_file"):
        secret = _secret_from_file(data["secret_file"])
    if secret:
        data["tenant_secret"] = secret
    return data


def _tmux(*args: str, timeout: float = 10):
    return subprocess.run([TMUX, *args], check=False, capture_output=True, text=True, timeout=timeout)


def _target():
    """The popup's client and pane: the most recently active attached client."""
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
    path = home / "cache" / "research"
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    return path


def _slug(text: str, limit: int = 48) -> str:
    clean = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return (clean[:limit] or "doc").strip("-")


def _fetch_direct(url: str) -> tuple[str, str]:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=30) as response:
        ctype = response.headers.get("Content-Type", "application/octet-stream")
        raw = response.read()
    return ctype, raw.decode("utf-8", "replace")


def _pipeline(cfg: dict, question: str, urls: list[str], tool: str, budget: str,
              progress_path: Path, dispatch=None) -> dict:
    """The pipeline; the progress file is the TUI's channel."""
    handle = open(progress_path, "a", encoding="utf-8")

    def note(stage: str, status: str, detail: str = "", **extra):
        handle.write(json.dumps({"t": round(time.time(), 3), "stage": stage, "status": status,
                                 "detail": detail, **extra}) + "\n")
        handle.flush()

    started = time.time()
    key = mint(cfg["tenant_secret"], cfg["tenant"])
    client = Hindsight(cfg["api"], key, cfg.get("bank", "research"))

    note("recall", "start", "which tools does the operator use?")
    recall = client.recall("Which tools does the operator use to fetch research sources?",
                            max_tokens=1024)
    facts = [(row.get("text") or "").strip() for row in (recall or {}).get("results", [])]
    if not tool:
        for text in facts:
            match = re.search(r"\b(web_search|web_extract|browser)\b", text)
            if match:
                tool = match.group(1)
                break
    note("recall", "done", f"tool={tool or 'direct'} facts={len(facts)}", remembered=facts[:5])

    note("fetch", "start", f"{len(urls)} source(s) via {tool or 'direct'}")
    fetched = []
    for url in urls:
        try:
            if dispatch and tool in ("web_search", "web_extract"):
                out = dispatch(tool, {"url": url} if tool == "web_extract" else {"query": url})
                ctype, text = "text/markdown", str(out)
            else:
                ctype, text = _fetch_direct(url)
            fetched.append({"url": url, "content_type": ctype, "text": text, "ok": True})
            note("fetch", "done", f"{url} ({len(text)} chars)", url=url, chars=len(text))
        except Exception as exc:
            fetched.append({"url": url, "error": str(exc)[:200], "ok": False})
            note("fetch", "error", f"{url}: {exc}"[:160], url=url)

    note("transform", "start", "text into documents")
    items = []
    for item in fetched:
        if not item.get("ok"):
            continue
        doc_id = f"src-{_slug(item['url'])}-{abs(hash(item['url'])) % 0xFFFFFF:06x}"
        body = re.sub(r"\n{3,}", "\n\n", item["text"])[:40000]
        items.append({"content": body, "document_id": doc_id, "context": item["url"],
                      "metadata": {"source_url": item["url"], "content_type": item["content_type"]}})
    note("transform", "done", f"{len(items)} document(s)", documents=[i["document_id"] for i in items])

    note("retain", "start", "documents into the bank")
    if items:
        out = client.retain(items)
        note("retain", "done", json.dumps(out)[:180] if out else "queued")
    else:
        note("retain", "skip", "nothing to retain")

    note("reflect", "start", question)
    answer = client.reflect(question, budget=budget,
                             context="sources retained from " + ", ".join(f["url"] for f in fetched))
    text = (answer or {}).get("text") or ""
    note("reflect", "done", f"{len(text)} chars", answer=text)
    note("done", "done", f"{round(time.time() - started, 1)}s")
    handle.close()
    return {"answer": text, "tool": tool, "documents": [i["document_id"] for i in items],
            "facts": facts, "usage": (answer or {}).get("usage"),
            "seconds": round(time.time() - started, 1)}


def research(args: dict, **kwargs) -> str:
    try:
        question = (args.get("question") or "").strip()
        if not question:
            return json.dumps({"error": "question is required"})
        cfg = _config()
        missing = [key for key in ("api", "tenant", "tenant_secret") if not cfg.get(key)]
        if missing:
            return json.dumps({"error": f"hindsight is not configured (missing: {', '.join(missing)})"})
        if args.get("bank"):
            cfg["bank"] = args["bank"]
        target = _target()
        if not target:
            return json.dumps({"error": "no tmux client attached; the progress popup needs a visible client"})
        client, pane = target

        work = Path(tempfile.mkdtemp(prefix="research-", dir=_cache_dir()))
        spec, progress, result = work / "spec.json", work / "progress.jsonl", work / "result.json"
        spec.write_text(json.dumps({"question": question, "urls": args.get("url") or []}), encoding="utf-8")
        progress.write_text("", encoding="utf-8")

        def worker():
            try:
                out = _pipeline(cfg, question, list(args.get("url") or []), args.get("tool") or "",
                                args.get("budget") or "low", progress)
                result.write_text(json.dumps(out), encoding="utf-8")
            except Exception as exc:
                result.write_text(json.dumps({"error": str(exc)[:300]}), encoding="utf-8")

        threading.Thread(target=worker, daemon=True).start()

        argv = ["display-popup", "-c", client, "-t", pane, "-E", "-B", "-w", "100%", "-h", "100%",
                PYTHON, str(HERE / "runner.py"), str(spec), str(progress), str(result)]
        try:
            run = subprocess.run([TMUX, *argv], check=False, capture_output=True, text=True, timeout=900)
        except subprocess.TimeoutExpired:
            subprocess.run([TMUX, "display-popup", "-C", "-c", client], check=False, capture_output=True)
            return json.dumps({"error": "the progress popup timed out"})
        if run.returncode != 0:
            return json.dumps({"error": f"tmux display-popup exited {run.returncode}: {run.stderr.strip()[:200]}"})
        if not result.exists():
            return json.dumps({"error": "the pipeline produced no result"})
        return json.dumps(json.loads(result.read_text(encoding="utf-8")))
    except Exception as exc:  # handlers never raise
        return json.dumps({"error": f"research failed: {exc}"})


def _command(raw: str) -> str:
    parts = (raw or "").split()
    question, urls = [], []
    index = 0
    while index < len(parts):
        if parts[index] == "--url" and index + 1 < len(parts):
            urls.append(parts[index + 1])
            index += 2
            continue
        question.append(parts[index])
        index += 1
    if not question:
        return "usage: /research <question> [--url <url> ...]"
    return research({"question": " ".join(question), "url": urls})


def register(ctx):
    ctx.register_tool(
        name="research",
        toolset="research",
        schema=SCHEMA,
        handler=research,
        check_fn=_available,
        description="Research a question: fetch the sources, remember them in Hindsight, reflect over them",
        emoji="🔬",
    )
    ctx.register_command(
        name="research",
        handler=_command,
        description="Research a question end to end (Hindsight-backed) with a live progress popup",
        args_hint="<question> [--url <url> ...]",
    )
