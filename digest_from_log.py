"""Turn a claude stream-json log into the day's digest file.

Usage: digest_from_log.py RAW.jsonl OUT.md EXIT_CODE ERR_FILE
Also appends one line of token usage to logs/usage.log.
"""
import json
import sys

raw, out, rc, err = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
CONNECTORS = {
    "Zoom": "mcp__claude_ai_Zoom_for_Claude__",
    "Gmail": "mcp__claude_ai_Gmail__",
    "Google Calendar": "mcp__claude_ai_Google_Calendar__",
}

events = []
for line in open(raw, errors="replace"):
    try:
        events.append(json.loads(line))
    except ValueError:
        pass

result = next((e for e in reversed(events) if e.get("type") == "result"), None)
calls = [
    block.get("name", "")
    for e in events
    if e.get("type") == "assistant"
    for block in (e.get("message", {}).get("content") or [])
    if block.get("type") == "tool_use"
]

head = []
body = ""
if result is None:
    msg = (open(raw, errors="replace").read()[-1500:] + open(err, errors="replace").read()).strip()
    head.append(f"AUTH FAILED: claude (exit {rc})\n\n```\n{msg[:2000]}\n```")
else:
    body = (result.get("result") or "").strip()
    if rc != 0 or result.get("is_error"):
        head.append(f"AUTH FAILED: claude run error (exit {rc}, {result.get('subtype')})")
    denied = sorted({
        d.get("tool_name", "?")
        for d in (result.get("permission_denials") or [])
        if d.get("tool_name", "").startswith("mcp__")
    })
    if denied:
        head.append("AUTH FAILED: connector call refused: " + ", ".join(denied))
    for name, prefix in CONNECTORS.items():
        if not any(c.startswith(prefix) for c in calls):
            head.append(f"AUTH FAILED: {name} (no call was made)")
    usage = result.get("usage") or {}
    mcp_calls = sum(c.startswith("mcp__") for c in calls)
    with open("logs/usage.log", "a") as f:
        f.write(
            f"{out} turns={result.get('num_turns')} mcp_calls={mcp_calls} "
            f"in={usage.get('input_tokens')} cache_read={usage.get('cache_read_input_tokens')} "
            f"cache_write={usage.get('cache_creation_input_tokens')} out={usage.get('output_tokens')} "
            f"cost_usd={result.get('total_cost_usd')}\n"
        )

with open(out, "w") as f:
    f.write(("\n".join(head) + "\n\n" if head else "") + body + "\n")
