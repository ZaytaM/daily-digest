#!/usr/bin/env bash
# Daily to-do digest. Runs one headless Claude call (Haiku) on prompt.md,
# writes digests/YYYY-MM-DD.md, logs the exit code, commits and pushes.
# The job never sends email; the only Gmail write it allows is create_draft.

# Cron runs with a minimal environment.
export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
export TZ="America/Chicago"
# dell3 is shared: digests and logs quote email, so keep every file private.
umask 077

REPO="$(cd "$(dirname "$0")" && pwd)"
cd "$REPO" || exit 1
mkdir -p digests logs

DATE="$(date +%F)"
OUT="digests/$DATE.md"
RAW="logs/$DATE.jsonl"

# Run the model from an empty folder outside the repo, so it sees no code,
# git history or CLAUDE.md and does not act as a coding assistant.
RUNDIR="$HOME/.cache/daily-digest-run"
mkdir -p "$RUNDIR" && chmod 700 "$RUNDIR"

# Read-only connector tools, plus Gmail create_draft. Anything else that would
# need approval is denied (--permission-prompts none); built-in code, file and
# web tools are blocked outright.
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
BLOCKED=(
  Bash Read Write Edit Glob Grep WebFetch WebSearch NotebookEdit Agent
  mcp__claude_ai_Gmail__send_message
  mcp__claude_ai_Gmail__reply
  mcp__claude_ai_Gmail__forward
)

DRAFT_NOTE="Today is $DATE (US Central). After building the digest, if Gmail works, save the digest text as one Gmail draft with subject \"To-do digest $DATE\" and no recipients. Never send email. Your final reply must be the digest itself, in Markdown."
# NO_DRAFT=1 (for test reruns) skips the Gmail draft.
if [ "${NO_DRAFT:-0}" = 1 ]; then
  DRAFT_NOTE="Today is $DATE (US Central). Do not create any Gmail draft and never send email. Your final reply must be the digest itself, in Markdown."
  KEEP=(); for t in "${ALLOWED[@]}"; do [ "$t" = mcp__claude_ai_Gmail__create_draft ] || KEEP+=("$t"); done
  ALLOWED=("${KEEP[@]}")
  BLOCKED+=(mcp__claude_ai_Gmail__create_draft)
fi

PROMPT="$(cat prompt.md)"
# closed.local.md (git-ignored, lives only on dell3) lists manuscripts closed
# outside email, e.g. declined through a journal website.
if [ -s closed.local.md ]; then
  PROMPT="$PROMPT

Closed outside email (declined or submitted through a journal website; never list these as open):
$(cat closed.local.md)"
fi

# Incremental mode (cheaper): start from the last good digest and read only
# journal email that arrived since it. The first run of each calendar month,
# FULL=1, or no usable previous digest means a full 8-month scan, so mistakes
# cannot last more than a month.
# PREV_DIGEST=path overrides which digest is used as the starting point.
PREV="${PREV_DIGEST:-}"
if [ -z "$PREV" ]; then
  for f in $(ls digests/20??-??-??.md 2>/dev/null | sort -r); do
    [ "$f" = "$OUT" ] && continue
    head -1 "$f" | grep -q -e "AUTH FAILED" -e "MISSING" && continue
    PREV="$f"; break
  done
fi
MODE=full
MONTH="$(date +%Y-%m)"
FIRST_OF_MONTH=1
for f in digests/"$MONTH"-??.md; do
  [ -e "$f" ] && [ "$f" != "$OUT" ] && FIRST_OF_MONTH=0 && break
done
if [ "${FULL:-0}" != 1 ] && [ "$FIRST_OF_MONTH" = 0 ] && [ -n "$PREV" ] && [ -s "$PREV" ]; then
  MODE=incremental
  SINCE="$(basename "$PREV" .md)"
  PROMPT="$PROMPT

INCREMENTAL MODE (this replaces the 8-month search in step 2):
The report sections of the previous digest below (from $SINCE) were correct on that day. Do not search the last 8 months. Instead search the journal systems only for email from $SINCE onward (Gmail \`after:$(echo "$SINCE" | tr - /)\` is inclusive), plus my sent mail from $SINCE onward.
- Add any new open report you find, with its due date and links.
- Update a listed report if a new email changes its due date, links or status, and remove it if a new email, the closed list or my instructions close it.
- Keep every other listed report exactly as it is (same title, due date, links and flag), except recompute days overdue for today and re-check the 30-day no-email flag against the dates shown.
- Ignore the previous digest's This week and Zoom sections; build those fresh.

----- PREVIOUS DIGEST ($SINCE) -----
$(cat "$PREV")
----- END PREVIOUS DIGEST -----"
fi
echo "$(date '+%F %T %Z') mode=$MODE prev=${PREV:-none}" >> logs/run.log

(
  cd "$RUNDIR" &&
  claude -p "$PROMPT" \
    --model sonnet \
    --allowedTools "${ALLOWED[@]}" \
    --disallowedTools "${BLOCKED[@]}" \
    --permission-prompts none \
    --append-system-prompt "$DRAFT_NOTE" \
    --max-budget-usd 0.50 \
    --no-session-persistence \
    --output-format stream-json --verbose
) > "$RAW" 2> "logs/$DATE.err"
RC=$?

# Build the digest from the result. Put AUTH FAILED at the top when the call
# failed, the login was refused, a connector call was refused, or a connector
# was never called at all (a silent failure).
python3 -I "$REPO/digest_from_log.py" "$RAW" "$OUT" "$RC" "logs/$DATE.err"

echo "$(date '+%F %T %Z') exit=$RC digest=$OUT" >> logs/run.log

# Email goes out from fac5 (send_digest.sh): dell3 cannot reach the mail
# relay, and headless Gmail sends are refused by the org.

git add "$OUT"
git commit -q -m "Digest $DATE"
# NO_PUSH=1 keeps the digest on dell3 (commit only, nothing sent to GitHub).
if [ "${NO_PUSH:-0}" = 1 ]; then
  echo "$(date '+%F %T %Z') push skipped (NO_PUSH=1)" >> logs/run.log
else
  git push -q
  echo "$(date '+%F %T %Z') push_exit=$?" >> logs/run.log
fi

exit $RC
