#!/usr/bin/env bash
# LIMITS block for Telegram relay (runs on a host with herdr + usage caches).
# Reset times use HERDR_LIMITS_TZ (for example UTC or Europe/Berlin); unset = the system timezone.
set -u
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh" "$HOME/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done
[ -n "${HERDR_LIMITS_TZ:-}" ] && export TZ=$HERDR_LIMITS_TZ
tz=${TZ:-system timezone}
echo "LIMITS (reset times: $tz)"
cl=${XDG_RUNTIME_DIR:-/tmp}/claude-herdr-meta/usage-limits
if [ -r "$cl" ]; then
  # shellcheck disable=SC1090
  . "$cl"
  fmt() { LC_ALL=C date -d "@$1" '+%a %d.%m %H:%M'; }
  echo "Claude  session ${SHARED_SESSION_PCT:-?}%  resets ${SHARED_SESSION_RESET_TS:+$(fmt "$SHARED_SESSION_RESET_TS")}"
  echo "Claude  week    ${SHARED_WEEK_PCT:-?}%  resets ${SHARED_WEEK_RESET_TS:+$(fmt "$SHARED_WEEK_RESET_TS")}"
  echo "        updated $(LC_ALL=C date -d "@${SHARED_FETCHED_AT:-0}" '+%d.%m %H:%M')"
else
  echo "Claude  no data"
fi
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cu="$HOME/.agent-sync/bin/cursor-usage.sh"
[ -x "$cu" ] || cu="$here/../../.agent-sync/bin/cursor-usage.sh"
[ -x "$cu" ] || cu=
cc=${CURSOR_USAGE_CACHE:-${XDG_RUNTIME_DIR:-/tmp}/cursor-usage}
if [ -n "$cu" ]; then "$cu" >/dev/null 2>&1; fi
if [ -r "$cc" ]; then
  eval "$(grep -E '^(AUTO|API|RESET|FETCHED)=[0-9]*$' "$cc")"
  echo "Cursor  Auto ${AUTO:-?}%  API ${API:-?}%  resets ${RESET:+$(LC_ALL=C date -d "@$RESET" '+%a %d.%m %H:%M')}"
  echo "        updated $(LC_ALL=C date -d "@${FETCHED:-0}" '+%d.%m %H:%M')"
else
  echo "Cursor  no data"
fi