#!/usr/bin/env bash
# telegram-bridge-stop.sh — Stop hook: if this pane's last turn was started from Telegram
# (marker written by telegram-bridge.sh), send the last assistant text back to that chat.
# The condition lives here, not in settings ("if:" is ignored by hooks).
set -u
payload=$(cat)
pane=${HERDR_PANE_ID:-}
[ -z "$pane" ] && pane=$(jq -r '.pane_id // .herdr_pane_id // empty' <<<"$payload" 2>/dev/null)
[ -n "$pane" ] || exit 0
state=${TG_STATE_DIR:-$HOME/.cache/telegram-bridge}
marker=$state/pending-${pane//:/_}
[ -f "$marker" ] || exit 0
chat=$(cat "$marker"); rm -f "$marker"

transcript=$(jq -r '.transcript_path // ""' <<<"$payload" 2>/dev/null)
[ -r "$transcript" ] || exit 0
text=$(jq -r '.last_assistant_message // .text // empty' <<<"$payload" 2>/dev/null)
if [ -z "$text" ] && [ -r "$transcript" ]; then
  text=$(jq -rs '
    [.[] | select(.role == "assistant" or .type == "assistant")]
    | last
    | if . == null then "" else
        ([.message.content[]? | select(.type == "text") | .text] | join("\n"))
      end' "$transcript" 2>/dev/null)
fi
[ -n "$text" ] || exit 0
# Skip reply if the turn was only tool calls (no user-visible text).
[ -n "${text//[[:space:]]/}" ] || exit 0

TG_BRIDGE_SOURCE_ONLY=1 source "$HOME/.claude/hooks/telegram-bridge.sh"
[ -r "$TG_ENV" ] && set -a && . "$TG_ENV" && set +a
space=$(herdr-spaces 2>/dev/null | awk -F"\t" -v p="$pane" '$4==p {print $3; exit}')
tg_reply "$chat" "[${space:-$pane}] $text"
