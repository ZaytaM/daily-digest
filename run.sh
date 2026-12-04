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
