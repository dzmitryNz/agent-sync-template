#!/usr/bin/env bash
# PreToolUse(*): warn (no block) when the same tool call (name + input) occurs
# 3+ times within the last 10 calls of a session: a sign the agent is looping.
# Backs the AGENTS.md rule: "same check fails twice with the same approach -> the approach is wrong".
# Test: repeat-call-guard.test.sh
set -u
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done
in=$(cat)
tool=$(jq -r '.tool_name // empty' <<<"$in")
case "$tool" in
  ""|TaskOutput|BashOutput|TaskGet|McpTaskCheck|ScheduleWakeup|Monitor|ReadNotifications) exit 0 ;;
esac
sid=$(jq -r '.session_id // "nosession"' <<<"$in" | tr -cd 'A-Za-z0-9_-')
dir="${REPEAT_GUARD_DIR:-${XDG_RUNTIME_DIR:-/tmp}/claude-repeat-guard}"
mkdir -p "$dir" 2>/dev/null || exit 0
f="$dir/$sid"
key=$(jq -cS '[.tool_name, .tool_input]' <<<"$in" | sha1sum | cut -c1-16)

{
  flock 9 2>/dev/null
  { tail -n 9 "$f" 2>/dev/null; echo "$key"; } >"$f.tmp" && mv "$f.tmp" "$f"
  n=$(grep -cx "$key" "$f")
} 9>"$f.lock"
find "$dir" -maxdepth 1 -type f -mtime +1 -delete 2>/dev/null

[ "${n:-0}" -ge 3 ] || exit 0
jq -n --arg t "$tool" --arg n "$n" \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:("repeat-call-guard: identical " + $t + " call " + $n + " times in the last 10 calls. If it keeps failing the same way, the approach is wrong: change it or ask the user instead of retrying.")}}'
