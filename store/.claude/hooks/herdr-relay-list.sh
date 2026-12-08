#!/usr/bin/env bash
# Full list for Telegram relay: all hosts + subscription limits from one host (HERDR_LIMITS_HOST, required for the limits block).
set -u
HOOKS=${HERDR_HOOKS:-$HOME/.claude/hooks}
"$HOOKS/herdr-spaces.sh" list "$@"
lim_host=${HERDR_LIMITS_HOST:-}
if [ -n "$lim_host" ] && [ -d "$HOME/.agent-sync/sessions/$lim_host" ]; then
  user=$(jq -r '.home' "$HOME/.agent-sync/sessions/$lim_host"/*.json 2>/dev/null | sort -u | head -1 | xargs -r basename)
  user=${user:-$USER}
  echo
  remote_run() {
    timeout 25 ssh -o BatchMode=yes -o ConnectTimeout=8 "$user@$lim_host" "$1" 2>/dev/null
  }
  limits=$(remote_run 'export XDG_RUNTIME_DIR=/run/user/$(id -u); ~/.claude/hooks/herdr-limits-footer.sh' 2>/dev/null) || limits=""
  if [ -z "$limits" ]; then
    addr=$(sed -n "s/^$lim_host=//p" "$HOME/.config/herdr-hosts.conf" 2>/dev/null | head -1)
    tc="$HOME/.local/bin/tailcat"
    if [ -n "$addr" ] && [ -x "$tc" ]; then
      limits=$(timeout 35 ssh -o BatchMode=yes -o ConnectTimeout=10 \
        -o ProxyCommand="$tc $addr 22" \
        -o UserKnownHostsFile="$HOME/.config/tailcat/known_hosts" \
        "$user@${lim_host}-tc" \
        'export XDG_RUNTIME_DIR=/run/user/$(id -u); ~/.claude/hooks/herdr-limits-footer.sh' 2>/dev/null) || true
    fi
  fi
  [ -n "$limits" ] && printf '%s\n' "$limits"
fi