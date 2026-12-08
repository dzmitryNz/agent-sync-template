#!/usr/bin/env bash
# UserPromptSubmit hook: tells the agent that agent-sync on this machine is stuck
# (a merge conflict did not resolve by itself, or the push is rejected). agent-sync.sh
# (note_sync_failure) writes the state file and removes it after a successful push.
# A desktop notification alone goes unseen, and the sync can sit stuck for a week.
# Tests: tests/sync-stuck-guard.sh
set -u
. "$(dirname "$(readlink -f "$0")")/lib/compat.sh" || exit 1

STUCK="${XDG_CACHE_HOME:-$HOME/.cache}/agent-sync/sync-stuck"
STATE_DIR="${XDG_RUNTIME_DIR:-/tmp}"
QUIET_MIN="${SYNC_STUCK_QUIET_MINUTES:-20}"

# Read all of stdin: otherwise the caller gets SIGPIPE (141).
payload="$(cat 2>/dev/null)"

[ -f "$STUCK" ] || exit 0

sid="$(jq -r '.session_id // "unknown"' <<<"$payload" 2>/dev/null)"
[ -n "$sid" ] || sid=unknown
marker="$STATE_DIR/agent-sync-stuck-warned-${sid//[^A-Za-z0-9]/_}"
if [ -f "$marker" ]; then
  age_min=$(( ( $(date +%s) - $(stat -c %Y "$marker" 2>/dev/null || echo 0) ) / 60 ))
  [ "$age_min" -lt "$QUIET_MIN" ] && exit 0
fi
touch "$marker" 2>/dev/null

since="$(sed -n 's/^since=//p' "$STUCK" | head -1)"
reason="$(sed -n 's/^reason=//p' "$STUCK" | head -1)"
files="$(sed -n 's/^file=//p' "$STUCK" | head -5 | paste -sd ' ' -)"
case "$since" in ''|*[!0-9]*) when="unknown time" ;; *) when="$(date -d "@$since" '+%Y-%m-%d %H:%M')" ;; esac

printf '[agent-sync] sync on this machine is stuck since %s (%s)%s. Tell the user in one line; fix only if asked.\n' \
  "$when" "${reason:-unknown reason}" "${files:+: $files}"
exit 0
