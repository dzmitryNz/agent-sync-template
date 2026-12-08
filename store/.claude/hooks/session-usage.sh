#!/usr/bin/env bash
set -uo pipefail
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done

# Guard against recursion: `claude -p` below spawns a child session that
# would otherwise re-trigger this same SessionStart hook.
if [ -n "${AGENT_SYNC_USAGE_HOOK_RUNNING:-}" ]; then
  exit 0
fi

CACHE="$HOME/.claude/cache/usage.txt"
CACHE_TTL=300

# Cache is fresh if younger than TTL and no "resets <date> (<tz>)" time in it has passed.
cache_fresh() {
  [ -s "$CACHE" ] || return 1
  local now line t
  now=$(date +%s)
  [ $((now - $(stat -c %Y "$CACHE"))) -lt "$CACHE_TTL" ] || return 1
  while IFS= read -r line; do
    if [[ $line =~ resets\ ([^\(]+)\ \(([^\)]+)\) ]]; then
      t=$(TZ="${BASH_REMATCH[2]}" date -d "${BASH_REMATCH[1]//,/}" +%s 2>/dev/null) || return 1
      [ "$t" -gt "$now" ] || return 1
    fi
  done < "$CACHE"
  return 0
}

if cache_fresh; then
  output=$(cat "$CACHE")
else
  output=$(AGENT_SYNC_USAGE_HOOK_RUNNING=1 timeout 20 claude -p "/usage" 2>/dev/null)
  status=$?

  if [ $status -ne 0 ] || [ -z "$output" ]; then
    exit 0
  fi

  mkdir -p "${CACHE%/*}" && printf '%s\n' "$output" > "$CACHE.$$" && mv "$CACHE.$$" "$CACHE"
fi

jq -n --arg ctx "$output" \
  '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: ("Current limit data (claude -p \"/usage\"), do not rely on stale numbers from memory:\n" + $ctx)}}' \
  2>/dev/null || exit 0
