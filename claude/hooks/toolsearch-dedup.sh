#!/usr/bin/env bash
# Rate-limits a repeated ToolSearch query: denies it after 5 executions of the
# same (session, query) pair within a sliding 10-minute window. Guards against
# runaway retry loops that re-bill the full context every call, while letting a
# legitimate later re-fetch (e.g. a deferred tool's schema load) through once
# the window has passed.
set -euo pipefail
WINDOW_MINUTES=10
THRESHOLD=5

INPUT=$(cat)
SESSION=$(printf '%s' "$INPUT" | jq -r '.session_id // "nosession"')
QUERY=$(printf '%s' "$INPUT" | jq -r '.tool_input.query // empty')
if [ -z "$QUERY" ]; then
  exit 0
fi

DIR="$HOME/.claude/cache/toolsearch-dedup"
mkdir -p "$DIR"
find "$DIR" -type f -mmin +720 -delete 2>/dev/null || true
KEY=$(printf '%s' "$SESSION:$QUERY" | md5sum | cut -d' ' -f1)
HITS_FILE="$DIR/$KEY"

now=$(date +%s)
window_start=$(( now - WINDOW_MINUTES * 60 ))

# Each prior execution logged one epoch timestamp per line. Keep only the
# hits inside the window, add this one, and deny past the threshold.
: > "$HITS_FILE.tmp"
if [ -f "$HITS_FILE" ]; then
  awk -v cutoff="$window_start" '$1 >= cutoff' "$HITS_FILE" >> "$HITS_FILE.tmp"
fi
echo "$now" >> "$HITS_FILE.tmp"
mv "$HITS_FILE.tmp" "$HITS_FILE"
HITS=$(wc -l < "$HITS_FILE")

if [ "$HITS" -gt "$THRESHOLD" ]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"This exact ToolSearch query has already been run %d times in the last %d minutes. It is not going to resolve. Stop retrying and proceed without this tool."}}\n' "$THRESHOLD" "$WINDOW_MINUTES"
fi
exit 0
