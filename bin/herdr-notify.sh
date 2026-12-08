#!/usr/bin/env bash
# Telegram message when an agent waits for a reply longer than the threshold: agent_status=blocked
# (AskUserQuestion / permission) or metadata tokens.wait=user while idle|done (a plain-text question).
# One message per waiting period.
# Runs from systemd timer herdr-notify.timer once per minute. Tests: tests/herdr-notify.sh
# Token and chat: HERDR_NOTIFY_ENV (default ~/.config/herdr-notify.env, chmod 600, not in git):
#   TELEGRAM_BOT_TOKEN=...  TELEGRAM_CHAT_ID=...   Missing file or values — exit silently.
# Env: HERDR_NOTIFY_BLOCKED_SEC (threshold, default 600);
#      HERDR_NOTIFY_REMOTE=1 — on a relay host: poll `herdr agent list` over SSH on every host from sessions/;
#      for tests HERDR_AGENTS_FILE (instead of `herdr agent list`), HERDR_WORKSPACES_FILE
#      (instead of `herdr workspace list`) and HERDR_NOTIFY_NOW (epoch).
set -uo pipefail
. "$(dirname "$(readlink -f "$0")")/lib/compat.sh" || exit 1

ENV_FILE=${HERDR_NOTIFY_ENV:-$HOME/.config/herdr-notify.env}
TOKEN="" CHAT=""
if [ -r "$ENV_FILE" ]; then
  while IFS='=' read -r k v; do
    case $k in TELEGRAM_BOT_TOKEN) TOKEN=$v ;; TELEGRAM_CHAT_ID) CHAT=$v ;; esac
  done < "$ENV_FILE"
fi
[ -n "$TOKEN" ] && [ -n "$CHAT" ] || exit 0
THRESHOLD=${HERDR_NOTIFY_BLOCKED_SEC:-600}
NOW=${HERDR_NOTIFY_NOW:-$(date +%s)}
STATE="${XDG_RUNTIME_DIR:-/tmp}/herdr-notify.state"   # pane \t status \t since \t notified

fetch_agents_remote() {
  local h user out addr tc combined='[]'
  P='export XDG_RUNTIME_DIR=/run/user/$(id -u); ~/.local/bin/herdr'
  for d in "$HOME"/.agent-sync/sessions/*/; do
    [ -d "$d" ] || continue
    h=$(basename "$d")
    user=$(jq -r '.home' "$d"/*.json 2>/dev/null | sort -u | head -1 | xargs -r basename)
    user=${user:-$USER}
    out=$(timeout 25 ssh -o BatchMode=yes -o ConnectTimeout=5 "$user@$h" "$P agent list" 2>&1) || true
    if ! jq -e '.result.agents' <<<"$out" >/dev/null 2>&1; then
      addr=$(sed -n "s/^$h=//p" "$HOME/.config/herdr-hosts.conf" 2>/dev/null | head -1)
      tc="$HOME/.local/bin/tailcat"
      if [ -n "$addr" ] && [ -x "$tc" ]; then
        out=$(timeout 40 ssh -o BatchMode=yes -o ConnectTimeout=10 \
          -o StrictHostKeyChecking=accept-new \
          -o UserKnownHostsFile="$HOME/.config/tailcat/known_hosts" \
          -o ProxyCommand="$tc $addr 22" \
          "$user@$h-tc" "$P agent list" 2>&1) || true
      fi
    fi
    jq -e '.result.agents' <<<"$out" >/dev/null 2>&1 || continue
    combined=$(jq -n --argjson acc "$combined" --argjson chunk "$(jq -c --arg h "$h" '[.result.agents[]? | . + {relay_host: $h}]' <<<"$out")" \
      '$acc + $chunk')
  done
  jq -n --argjson agents "$combined" '{result: {agents: $agents}}'
}

if [ -n "${HERDR_AGENTS_FILE:-}" ]; then
  json=$(cat "$HERDR_AGENTS_FILE") || exit 0
elif [ "${HERDR_NOTIFY_REMOTE:-0}" = 1 ]; then
  json=$(fetch_agents_remote) || exit 0
else
  json=$(herdr agent list 2>/dev/null) || exit 0
fi

if [ -n "${HERDR_WORKSPACES_FILE:-}" ]; then ws_json=$(cat "$HERDR_WORKSPACES_FILE") || ws_json='{"result":{"workspaces":[]}}'
else ws_json=$(herdr workspace list 2>/dev/null) || ws_json='{"result":{"workspaces":[]}}'
fi

declare -A p_status p_since p_sent
if [ -f "$STATE" ]; then
  while IFS=$'\t' read -r pane st since sent; do
    p_status[$pane]=$st; p_since[$pane]=$since; p_sent[$pane]=$sent
  done < "$STATE"
fi

send() { # send <title> <message>; token in curl -K config, not argv
  jq -nc --arg c "$CHAT" --arg t "⏳ $1"$'\n'"$2" '{chat_id:$c, text:$t}' \
    | curl -fsS -m 10 -K <(printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$TOKEN") \
        -H 'Content-Type: application/json' --data-binary @- >/dev/null 2>&1
}

tmp="$STATE.tmp"; : > "$tmp"
while IFS=$'\t' read -r pane st title cwd space; do
  [ -n "$pane" ] || continue
  [ -z "$space" ] || [ "$space" = null ] && space="${pane%%:*}"
  if [ "${p_status[$pane]:-}" = "$st" ]; then since=${p_since[$pane]}; sent=${p_sent[$pane]}
  else since=$NOW; sent=0
  fi
  if { [ "$st" = blocked ] || [ "$st" = wait_user ]; } && [ "$sent" = 0 ] && [ $((NOW - since)) -ge "$THRESHOLD" ]; then
    mins=$(( (NOW - since) / 60 ))
    rh=$(jq -r --arg p "$pane" '.result.agents[]? | select(.pane_id==$p) | .relay_host // empty' <<<"$json")
    send "Agent waiting for reply · $space" "${rh:-$(hostname -s)} · $pane · ${title:+$title · }${cwd##*/} · ${mins} min" && sent=1
  fi
  printf '%s\t%s\t%s\t%s\n' "$pane" "$st" "$since" "$sent" >> "$tmp"
done < <(jq -s -r '
  (.[0].result.agents // []) as $agents |
  ([.[1].result.workspaces[]? | {key: .workspace_id, value: .label}] | from_entries) as $labels |
  $agents[] |
  . as $a |
  (if ($a.agent_status == "blocked") then "blocked"
   elif (($a.tokens.wait // "") == "user")
        and (($a.agent_status == "idle") or ($a.agent_status == "done")
             or ($a.agent_status == "working"))
     then "wait_user"
   else empty end) as $ns |
  select($ns != null) |
  [$a.pane_id, $ns, ($a.terminal_title_stripped // $a.title // ""),
   ($a.cwd // ""),
   ($labels[$a.workspace_id] // $a.workspace_id // "-")] | @tsv
' <(printf '%s' "$json") <(printf '%s' "$ws_json"))
mv "$tmp" "$STATE"
