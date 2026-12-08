#!/usr/bin/env bash
# Board + plain-text question helpers for herdr-pane-meta.sh (sourced, not executed).
# Sets: BOARD_TASK, BOARD_WAIT, PLAIN_QUESTION (0|1). Uses AGENT_SEQ in caller state file.

board_clip() {
  clip "$1" "${2:-48}"
}

# Last assistant text from Claude or Cursor transcript jsonl.
board_last_assistant_text() {
  local transcript=$1 text
  [ -n "$transcript" ] || return 1
  [ -r "$transcript" ] || return 1
  text=$(jq -s -r '
    def texts:
      if (.message.content? | type) == "array" then
        [.message.content[]? | select(.type? == "text" or .type? == "text_delta") |
          (.text // "")] | join("\n")
      elif (.message.content? | type) == "string" then .message.content
      else "" end;
    [.[]
      | select((.type? == "assistant") or (.role? == "assistant"))
      | texts
      | select(length > 0)
    ] | last // ""' "$transcript" 2>/dev/null)
  [ -n "$text" ] || return 1
  printf '%s' "$text"
}

# Explicit marker or last non-empty line ends with ? (same idea as deferred/sweep.py).
board_message_is_question() {
  local text=$1 line
  [ -n "$text" ] || return 1
  case "$text" in
    *'[awaiting-user]'*|*'<!-- awaiting-user -->'*) return 0 ;;
  esac
  line=$(printf '%s\n' "$text" | sed '/^[[:space:]]*$/d' | tail -1 | tr -d '\r')
  [ -n "$line" ] || return 1
  line=$(printf '%s' "$line" | sed 's/[[:space:]_*`~]*$//')
  [[ "$line" == *'?' ]] && return 0
  return 1
}

board_role_from_request_tag() {
  case "$1" in
    DEV)     printf '%s' 'Developer' ;;
    QA)      printf '%s' 'QA' ;;
    REVIEW)  printf '%s' 'Review' ;;
    DB)      printf '%s' 'DB' ;;
    LOGS)    printf '%s' 'Logs' ;;
    DEVOPS)  printf '%s' 'DevOps' ;;
    DOCS)    printf '%s' 'Docs' ;;
    PM)      printf '%s' 'PM' ;;
    OBSERVER) printf '%s' 'Observer' ;;
    *)       return 1 ;;
  esac
}

board_parse_prompt() {
  local prompt=$1 plan tag role
  BOARD_TASK="${TASK:-}"
  BOARD_WAIT="${WAITING:-}"

  plan=$(sed -nE 's/.*[Pp]lan:[[:space:]]*~?\/[^[:space:]]*\/plans\/([^[:space:]]+).*/\1/p' <<<"$prompt" | head -1)
  [ -z "$plan" ] && plan=$(sed -nE 's/.*(\.claude\/plans\/[^[:space:]]+).*/\1/p' <<<"$prompt" | head -1)
  if [ -n "$plan" ]; then
  plan="${plan##*/}"
  plan="${plan%.md}"
  BOARD_TASK=$(board_clip "$plan" 40)
  fi

  tag=$(sed -nE 's/^[[:space:]]*\[([A-Z][A-Z0-9 _-]*)\].*/\1/p' <<<"$prompt" | head -1)
  if [ -n "$tag" ]; then
    case "$tag" in
      *RESULT*|*BLOCKED*|*ANSWER*)
        BOARD_WAIT='-'
        ;;
      *REQUEST*)
        [ -z "$BOARD_TASK" ] && BOARD_TASK=$(board_clip "$tag" 40)
        if [ -n "${BOARD_WS_STANDING:-}" ] && [ "${BOARD_WS_STANDING:-}" = 1 ]; then
          tag_key=${tag%% *}
          if role=$(board_role_from_request_tag "$tag_key" 2>/dev/null); then
            BOARD_WAIT="$role"
          else
            BOARD_WAIT='-'
          fi
        else
          BOARD_WAIT='-'
        fi
        ;;
    esac
  else
    BOARD_WAIT='-'
  fi

  if [ -z "$BOARD_TASK" ] && [ -n "$TITLE" ]; then
    BOARD_TASK=$(board_clip "$TITLE" 40)
  fi
}

board_apply_plain_question_stop() {
  local transcript=$1 text qline
  text=$(board_last_assistant_text "$transcript") || return 1
  board_message_is_question "$text" || return 1
  qline=$(printf '%s\n' "$text" | sed '/^[[:space:]]*$/d' | tail -1)
  BLOCKED=$(clip "$qline" 40)
  [ -z "$BLOCKED" ] && BLOCKED='waiting for an answer'
  BOARD_WAIT='user'
  WAITING='user'
  PLAIN_QUESTION=1
  # Do not call report-agent: blocked colors the space and herdr-spaces send needs idle.
  # Telegram goes through herdr-notify.sh on tokens.wait=user (idle/done).
  return 0
}

board_clear_plain_question() {
  [ "${PLAIN_QUESTION:-0}" = 1 ] || return 0
  PLAIN_QUESTION=0
}