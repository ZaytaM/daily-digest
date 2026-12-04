#!/usr/bin/env bash
# Daily to-do digest. Runs one headless Claude call (Haiku) on prompt.md,
# writes digests/YYYY-MM-DD.md, logs the exit code, commits and pushes.
# The job never sends email; the only Gmail write it allows is create_draft.

# Cron runs with a minimal environment.
export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
export TZ="America/Chicago"

cd "$(dirname "$0")" || exit 1
mkdir -p digests logs

DATE="$(date +%F)"
OUT="digests/$DATE.md"
RAW="logs/$DATE.json"

# Read-only connector tools, plus Gmail create_draft. Everything else is denied
# (--permission-prompts none), and --tools removes Bash, file and web tools.
ALLOWED=(
  ToolSearch
  mcp__claude_ai_Zoom_for_Claude__recordings_list
  mcp__claude_ai_Zoom_for_Claude__search_meetings
  mcp__claude_ai_Zoom_for_Claude__get_meeting_assets
  mcp__claude_ai_Zoom_for_Claude__get_recording_resource
  mcp__claude_ai_Gmail__search_threads
  mcp__claude_ai_Gmail__get_thread
  mcp__claude_ai_Gmail__get_message
  mcp__claude_ai_Gmail__create_draft
  mcp__claude_ai_Google_Calendar__list_calendars
  mcp__claude_ai_Google_Calendar__list_events
)

DRAFT_NOTE="Today is $DATE (US Central). After building the digest, if Gmail works, save the digest text as one Gmail draft with subject \"To-do digest $DATE\" and no recipients. Never send email. Your final reply must be the digest itself, in Markdown."

claude -p "$(cat prompt.md)" \
  --model haiku \
  --tools ToolSearch \
  --allowedTools "${ALLOWED[@]}" \
  --disallowedTools mcp__claude_ai_Gmail__send_message mcp__claude_ai_Gmail__reply mcp__claude_ai_Gmail__forward \
  --permission-prompts none \
  --append-system-prompt "$DRAFT_NOTE" \
  --max-budget-usd 0.50 \
  --no-session-persistence \
  --output-format json \
  > "$RAW" 2> "logs/$DATE.err"
RC=$?

# Turn the JSON result into the digest. If the call failed, the login was
# refused, or a connector tool was denied, put AUTH FAILED at the top.
python3 -I - "$RAW" "$OUT" "$RC" "logs/$DATE.err" <<'PY'
import json, sys
raw, out, rc, err = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
try:
    d = json.load(open(raw))
except Exception:
    d = None
lines = []
if d is None:
    msg = (open(raw).read() + open(err).read()).strip()
    lines.append(f"AUTH FAILED: claude (exit {rc})\n\n```\n{msg[:2000]}\n```\n")
    body = ""
else:
    body = (d.get("result") or "").strip()
    denials = d.get("permission_denials") or []
    if rc != 0 or d.get("is_error"):
        lines.append(f"AUTH FAILED: claude run error (exit {rc}, subtype {d.get('subtype')})\n")
    if denials:
        names = sorted({x.get("tool_name", "?") for x in denials})
        lines.append("AUTH FAILED: tool call refused: " + ", ".join(names) + "\n")
    u = d.get("usage") or {}
    stats = (f"tokens in={u.get('input_tokens')} cache_read={u.get('cache_read_input_tokens')} "
             f"cache_write={u.get('cache_creation_input_tokens')} out={u.get('output_tokens')} "
             f"cost_usd={d.get('total_cost_usd')}")
    open("logs/usage.log", "a").write(f"{out} {stats}\n")
open(out, "w").write("".join(lines) + ("\n" if lines else "") + body + "\n")
PY

echo "$(date '+%F %T %Z') exit=$RC digest=$OUT" >> logs/run.log

git add "$OUT"
git commit -q -m "Digest $DATE" && git push -q
echo "$(date '+%F %T %Z') push_exit=$?" >> logs/run.log

exit $RC
