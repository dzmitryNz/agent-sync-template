#!/usr/bin/env bash
# telegram-bridge.sh — Telegram bot -> herdr pane(s). One bot token = one getUpdates poller.
# Owner host (TG_BRIDGE_OWNER=1): long-poll always; route to any host/space via herdr-spaces.
# Other hosts: do not run this script (409 if two pollers share the token).
#
# Syntax (private chat, TG_ALLOWED_ID):
#   to-<host> <text>              -> default space (TG_DEFAULT_SPACE, default Telegram)
#   to-<host>/<space> <text>      -> labeled herdr space on that host
#   to-<host>/<space>: <text>     -> same
#   list spaces | list agents     -> table from herdr-agents-table (all hosts)
#
# Reply: telegram-bridge-stop.sh (Stop hook) on the host that answered.
# OPTIONAL feature. Needs its own env file ~/.claude/channels/telegram/.env (chmod 600, never in git):
# TELEGRAM_BOT_TOKEN and TG_ALLOWED_ID, see relay/telegram.env.example. Without the file the script exits.
set -u

TG_ENV=${TG_ENV:-$HOME/.claude/channels/telegram/.env}
[ -r "$TG_ENV" ] && set -a && . "$TG_ENV" && set +a
TG_ALLOWED_ID=${TG_ALLOWED_ID:-}   # required: your numeric Telegram user id; empty = every message is ignored
TG_DEFAULT_SPACE=${TG_DEFAULT_SPACE:-Telegram}
TG_BRIDGE_OWNER=${TG_BRIDGE_OWNER:-0}
TG_PREFIX=${TG_PREFIX:-to-$(hostname -s | tr "[:upper:]" "[:lower:]")}
TG_SPACE=${TG_SPACE:-$TG_DEFAULT_SPACE}
TG_STATE_DIR=${TG_STATE_DIR:-$HOME/.cache/telegram-bridge}
HERDR_SPACES=${HERDR_SPACES:-$HOME/.claude/hooks/herdr-spaces.sh}
mkdir -p "$TG_STATE_DIR"

tg_api() {
  local method=$1; shift
  curl -s --max-time 70 -K - "$@" <<<"url = \"https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/${method}\""
}

tg_reply() {
  local chat=$1 text=$2 mode=${3:-} i
  for i in 0 1 2; do
    [ -n "$text" ] || break
    tg_api sendMessage -d "chat_id=$chat" ${mode:+-d "parse_mode=$mode"} --data-urlencode "text=${text:0:3900}" >/dev/null
    text=${text:3900}
  done
}

local_host() {
  hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]'
}

host_aliases() {
  printf '%s\n' "$(hostname)" "$(hostname -s 2>/dev/null)"
}

resolve_pane_local() {
  local space=$1
  herdr-spaces list "$(hostname)" 2>/dev/null |
    awk -F'\t' -v n="$space" '$3 == n || index($3, n "-") == 1 {print $4; exit}'
}

poll_allowed() {
  if [ "$TG_BRIDGE_OWNER" = 1 ]; then
    return 0
  fi
  [ -n "$(resolve_pane_local "$TG_SPACE")" ]
}

backoff_for() {
  [ "$(jq -r '.error_code // 0' <<<"$1" 2>/dev/null)" = 409 ] && echo 60 || echo 10
}

remote_user() {
  local host=$1
  jq -r '.home' "$HOME/.agent-sync/sessions/$host"/*.json 2>/dev/null |
    sort -u | head -1 | xargs -r basename
}

remote_run() {
  local host=$1 cmd=$2
  local user out rc addr tc
  user=$(remote_user "$host")
  user=${user:-$USER}
  out=$(timeout 30 ssh -o BatchMode=yes -o ConnectTimeout=5 "$user@$host" "$cmd" 2>&1); rc=$?
  if [ $rc -ne 255 ] && [ $rc -ne 124 ] && ! grep -q 'login.tailscale.com' <<<"$out"; then
    printf '%s' "$out"
    return $rc
  fi
  addr=$(sed -n "s/^$host=//p" "$HOME/.config/herdr-hosts.conf" 2>/dev/null | head -1)
  tc="$HOME/.local/bin/tailcat"
  if [ -z "$addr" ] || [ ! -x "$tc" ]; then
    printf '%s' "$out"
    return $rc
  fi
  timeout 60 ssh -o BatchMode=yes -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=accept-new \
    -o UserKnownHostsFile="$HOME/.config/tailcat/known_hosts" \
    -o ProxyCommand="$tc $addr 22" \
    "$user@$host-tc" "$cmd" 2>&1
}

write_pending_marker() {
  local host=$1 pane=$2 chat=$3
  local key=${pane//:/_}
  if [ "$host" = "$(hostname)" ] || [ "$host" = "$(hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]')" ]; then
    printf '%s' "$chat" > "$TG_STATE_DIR/pending-$key"
    return
  fi
  local b64
  b64=$(printf '%s' "$chat" | base64 -w0 2>/dev/null || printf '%s' "$chat" | base64 | tr -d '\n')
  remote_run "$host" "mkdir -p ~/.cache/telegram-bridge; printf '%s' \"\$(printf '%s' '$b64' | base64 -d)\" > ~/.cache/telegram-bridge/pending-$key" >/dev/null 2>&1
}

match_list_command() {
  case "${1,,}" in
    "give me list spaces"|"give me list agents"|"give me list of spaces" \
    |"give me list of agents"|"list spaces"|"list space"|"list agents") return 0 ;;
  esac
  return 1
}

# parse_route text -> prints: host|space|body (one line, tab-separated)
parse_route() {
  local text=$1 lower host rest space body sp
  lower=${text,,}
  shopt -s extglob
  case "$lower" in
    to-*)
      if [[ "$lower" =~ ^to-([a-z0-9][a-z0-9-]*)([[:space:]:,]|$)(.*)$ ]]; then
        host="${BASH_REMATCH[1]}"
        rest="${BASH_REMATCH[3]}"
        rest=${rest##+([[:space:]:,])}
      else
        return 1
      fi
      ;;
    *)
      if [ "$TG_BRIDGE_OWNER" != 1 ]; then
        case "$lower" in
          "$TG_PREFIX"|"$TG_PREFIX"[[:space:]:,]*)
            host=$(local_host)
            rest=${text:${#TG_PREFIX}}
            rest=${rest##+([[:space:]:,])}
            ;;
          *) return 1 ;;
        esac
      else
        return 1
      fi
      ;;
  esac
  [ -n "$rest" ] || return 1

  space=$TG_DEFAULT_SPACE
  body=$rest
  if [[ "$rest" =~ ^([A-Za-z0-9][A-Za-z0-9_-]{0,47})/ ]]; then
    sp=${BASH_REMATCH[1]}
    if [[ "$sp" != *" "* ]] && [[ "$sp" != *"("* ]] && [[ "$sp" != *"/"* ]]; then
      space=$sp
      body=${rest#*/}
      body=${body##+([[:space:]:,])}
    fi
  fi
  body=${body#"${body%%[![:space:]]*}"}
  if [[ "$body" == *:* ]]; then
  btrim=${body%%:*}
    if [ "${#btrim}" -le 48 ] && [[ "$btrim" != *" "* ]]; then
      case "$btrim" in
        "$TG_DEFAULT_SPACE"|Telegram|*" "*) ;;
        *)
          if herdr-spaces list 2>/dev/null | awk -F'\t' -v n="$btrim" '$3==n || index($3,n"-")==1 {found=1; exit} END{exit !found}'; then
            space=$btrim
            body=${body#*:}
            body=${body##+([[:space:]])}
          fi
          ;;
      esac
    fi
  fi
  printf '%s\t%s\t%s' "$host" "$space" "$body"
}

send_to_route() {
  local host=$1 space=$2 body=$3 chat=$4
  local msg out pane routed_host
  msg="[via Telegram] $body"
  if ! out=$(printf '%s' "$msg" | "$HERDR_SPACES" send "$host" "$space" 2>&1); then
    err=$(head -1 <<<"$out")
  case "$err" in busy*) tg_reply "$chat" "$host/$space is busy (working). Wait for idle or use list spaces." ;;
    *) tg_reply "$chat" "Send failed ($host/$space): $err" ;; esac
    return 1
  fi
  pane=$(awk -F'\t' '/^sent\t/ {print $2}' <<<"$out" | tail -1)
  pane=${pane#"$host "}
  if [ -z "$pane" ]; then
    pane=$("$HERDR_SPACES" list "$host" 2>/dev/null |
      awk -F'\t' -v n="$space" '$3 == n || index($3, n "-") == 1 {print $4; exit}')
  fi
  if [ -z "$pane" ]; then
    tg_reply "$chat" "Sent to $host/$space but pane unknown (no auto-reply)."
    return 0
  fi
  write_pending_marker "$host" "$pane" "$chat"
  tg_reply "$chat" "→ $host/$space ($pane)"
}

handle_update() {
  local u=$1 from chat ctype text route host space body
  from=$(jq -r '.message.from.id // empty' <<<"$u")
  chat=$(jq -r '.message.chat.id // empty' <<<"$u")
  ctype=$(jq -r '.message.chat.type // empty' <<<"$u")
  text=$(jq -r '.message.text // empty' <<<"$u")
  [ -n "$TG_ALLOWED_ID" ] && [ "$from" = "$TG_ALLOWED_ID" ] && [ "$chat" = "$from" ] && [ "$ctype" = private ] || return 0
  shopt -s extglob
  route=$(parse_route "$text") || return 0
  IFS=$'\t' read -r host space body <<<"$route"
  [ -n "$body" ] || return 0
  case "${body,,}" in
    \[telegram\]*|\[via\ telegram\]*)
      tg_reply "$chat" "This looks like a quote from the chat. Send a new request: to-host-a list spaces, or to-host-a <question>."
      return 0
      ;;
  esac
  if match_list_command "$body"; then
    if [ -z "${TG_LIST_CMD:-}" ]; then
      if [ "$TG_BRIDGE_OWNER" = 1 ]; then
        TG_LIST_CMD="$HOME/.claude/hooks/herdr-relay-list.sh"
      else
        TG_LIST_CMD="$HOME/.claude/hooks/herdr-agents-table.sh"
      fi
    fi
    local listing
    listing=$(eval "$TG_LIST_CMD" 2>&1) || listing="list failed ($?)"
    [ -n "$listing" ] || listing="(empty)"
    tg_reply "$chat" "<pre>$(sed 's/&/\&amp;/g;s/</\&lt;/g;s/>/\&gt;/g' <<<"$listing")</pre>" html
    return 0
  fi
  send_to_route "$host" "$space" "$body" "$chat"
}

main() {
  [ -n "${TELEGRAM_BOT_TOKEN:-}" ] || { echo "no TELEGRAM_BOT_TOKEN in $TG_ENV" >&2; exit 1; }
  [ -n "$TG_ALLOWED_ID" ] || { echo "no TG_ALLOWED_ID in $TG_ENV (your numeric Telegram user id)" >&2; exit 1; }
  if [ "$TG_BRIDGE_OWNER" != 1 ]; then
    echo "telegram-bridge: not TG_BRIDGE_OWNER — polling only if space $TG_SPACE exists; prefer one owner host" >&2
  fi
  local off_file=$TG_STATE_DIR/offset offset resp u last
  offset=$(cat "$off_file" 2>/dev/null || echo 0)
  while :; do
    poll_allowed || { sleep 30; continue; }
    resp=$(tg_api getUpdates -d "offset=$offset" -d timeout=50 -d 'allowed_updates=["message"]') || { sleep 5; continue; }
    if [ "$(jq -r '.ok // false' <<<"$resp" 2>/dev/null)" != true ]; then
      echo "getUpdates: $(jq -r '.description // "bad response"' <<<"$resp" 2>/dev/null)" >&2
      sleep "$(backoff_for "$resp")"
      continue
    fi
    while IFS= read -r u; do
      [ -n "$u" ] && handle_update "$u"
    done < <(jq -c '.result[]' <<<"$resp")
    last=$(jq -r '[.result[].update_id] | max // empty' <<<"$resp")
    if [ -n "$last" ]; then offset=$((last + 1)); echo "$offset" > "$off_file"; fi
  done
}

[ -n "${TG_BRIDGE_SOURCE_ONLY:-}" ] || main