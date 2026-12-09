#!/bin/sh
# Converge the hermes session toolsets, disabled MCP servers, enabled plugins and the
# tool search mode in config.yaml.
# usage: hermes-toolsets <config.yaml> <cli-toolsets,comma> <disabled-mcp,comma> [enabled-plugins,comma] [plugin-toolsets,comma] [tool-search]
set -eu
exec "${PYTHON:-python3}" - "$1" "$2" "${3:-}" "${4:-}" "${5:-}" "${6:-}" <<'PYEOF'
import os
import re
import sys

cfg, want_raw, off_raw, plug_raw = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
plugins = [t for t in plug_raw.split(",") if t]
plugin_toolsets = [t for t in sys.argv[5].split(",") if t]
want = [t for t in want_raw.split(",") if t]
off = [t for t in off_raw.split(",") if t]
tool_search = sys.argv[6]

if not os.path.exists(cfg):
    print("workstation: hermes toolsets ensure deferred — no config.yaml yet")
    sys.exit(0)

text = open(cfg, encoding="utf-8").read()
changed = []

m = re.search(r"(known_builtin_toolsets:\n  cli:\n)((?:    - [a-z_]+\n)+)", text)
if m:
    current = [l.split("    - ")[1] for l in m.group(2).splitlines()]
    if current != want:
        block = "known_builtin_toolsets:\n  cli:\n" + "".join(
            f"    - {t}\n" for t in want
        )
        text = text[: m.start()] + block + text[m.end() :]
        changed.append(f"cli toolsets {len(current)} -> {len(want)}")

for name in off:
    key = f"mcp_servers:\n  {name}:"
    if key not in text:
        continue
    rest = text[text.index(key) :]
    nxt = re.search(r"\n(?=\S)", rest[len(key):])
    end = len(key) + nxt.start() if nxt else len(rest)
    seg = rest[:end]
    if re.search(r"^    enabled: true$", seg, re.M):
        new_seg = re.sub(r"^    enabled: true$", "    enabled: false", seg, count=1, flags=re.M)
        if new_seg != seg:
            text = text.replace(seg, new_seg)
            changed.append(f"mcp {name} disabled")

if plugins:
    m = re.search(r"^plugins:\n(?:(?:  .*|\s*)\n)*?  enabled:(?: \[\])?\n((?:    - .+\n)*)", text, re.M)
    if m:
        current = [l.split("    - ", 1)[1].strip() for l in m.group(1).splitlines()]
        missing = [p for p in plugins if p not in current]
        if missing:
            head = text.index("  enabled:", m.start())
            items = "".join(f"    - {p}\n" for p in current + missing)
            text = text[:head] + "  enabled:\n" + items + text[m.end() :]
            changed.append("plugins enabled: " + ",".join(missing))
    elif not re.search(r"^plugins:", text, re.M):
        text += "plugins:\n  enabled:\n" + "".join(f"    - {p}\n" for p in plugins)
        changed.append("plugins enabled: " + ",".join(plugins))
    else:
        print("workstation: hermes plugins ensure deferred — plugins.enabled not found in config.yaml")

m = re.search(r"^platform_toolsets:\n  cli: \[([^\]\n]*)\]$", text, re.M)
b = re.search(r"^platform_toolsets:\n  cli:\n((?:    - .+\n)+)", text, re.M)
if m and plugin_toolsets:
    current = [t.strip() for t in m.group(1).split(",") if t.strip()]
    missing = [t for t in plugin_toolsets if t not in current]
    if missing:
        block = "platform_toolsets:\n  cli: [" + ", ".join(current + missing) + "]"
        text = text[: m.start()] + block + text[m.end() :]
        changed.append("cli platform toolsets: " + ",".join(missing))
elif b and plugin_toolsets:
    current = [l.split("- ", 1)[1].strip() for l in b.group(1).splitlines()]
    missing = [t for t in plugin_toolsets if t not in current]
    if missing:
        text = text[: b.end()] + "".join(f"    - {t}\n" for t in missing) + text[b.end() :]
        changed.append("cli platform toolsets: " + ",".join(missing))

if tool_search:
    m = re.search(r'^tools:\n  tool_search:\n    enabled: *"?([a-z]+)"? *$', text, re.M)
    if m:
        if m.group(1) != tool_search:
            text = (
                text[: m.start()]
                + f'tools:\n  tool_search:\n    enabled: "{tool_search}"'
                + text[m.end() :]
            )
            changed.append(f"tool search {m.group(1)} -> {tool_search}")
    elif re.search(r"^tools:$", text, re.M):
        head = re.search(r"^tools:$", text, re.M).end()
        text = text[:head] + f'\n  tool_search:\n    enabled: "{tool_search}"' + text[head:]
        changed.append(f"tool search -> {tool_search}")
    else:
        print("workstation: hermes tool search ensure deferred — no tools block in config.yaml")

if changed:
    open(cfg, "w", encoding="utf-8").write(text)
    print("workstation: hermes toolsets converged — " + "; ".join(changed))
PYEOF
