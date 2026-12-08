#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIB="$ROOT/store/.claude/hooks/herdr-pane-board.sh"
META="$ROOT/store/.claude/hooks/herdr-pane-meta.sh"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n     %s\n' "$1" "${2:-}"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else fail "$d" "failed: $*"; fi; }

setup() {
  TMP="$(mktemp -d)"
  export HERDR_ENV=1 HERDR_PANE_ID=w1:p1
  export SOURCE=test-hook AGENT_NAME=claude
  mkdir -p "$TMP/bin" "$TMP/run/claude-herdr-meta"
  export XDG_RUNTIME_DIR="$TMP/run"
  STATE_DIR="$XDG_RUNTIME_DIR/claude-herdr-meta"
  export STATE_DIR
  clip() { jq -rn --arg s "$1" --argjson n "${2:-60}" \
    '$s | gsub("\\s+";" ") | if (.|length) > $n then .[0:$n-1] + "…" else . end'; }
  . "$LIB"
  TRANSCRIPT="$TMP/transcript.jsonl"
}

teardown() { rm -rf "$TMP"; }
run_test() { printf '%s\n' "$1"; setup; "$2"; teardown; }

t_question_last_line() {
  check "question on the last line" \
    board_message_is_question $'Made the edits.\nContinue?'
  if board_message_is_question 'Done, see the diff.'; then
    fail "no question mark, no question" "false positive"
  else
    ok "no question mark, no question"
  fi
}

t_question_marker() {
  check "explicit marker" \
    board_message_is_question 'Need access. [awaiting-user]'
}

t_assistant_extract() {
  printf '%s\n' \
    '{"type":"assistant","message":{"content":[{"type":"text","text":"intro"}]}}' \
    '{"role":"assistant","message":{"content":[{"type":"text","text":"What next?"}]}}' \
    >"$TRANSCRIPT"
  local out
  out=$(board_last_assistant_text "$TRANSCRIPT")
  check "last assistant reply" [ "$out" = 'What next?' ]
  PLAIN_QUESTION=0
  AGENT_SEQ=0
  BLOCKED=''
  check "stop sets wait=user" board_apply_plain_question_stop "$TRANSCRIPT"
  check "PLAIN_QUESTION" [ "${PLAIN_QUESTION:-0}" = 1 ]
  check "BLOCKED label" [ -n "${BLOCKED:-}" ]
}

t_parse_plan() {
  TITLE=''
  TASK=''; WAITING='-'
  board_parse_prompt '[DEV REQUEST]
Plan: ~/.claude/plans/acme-foo-bar.md
From: w1:p1'
  check "task from the plan" [ "$BOARD_TASK" = acme-foo-bar ]
  check "wait on a request" [ "$BOARD_WAIT" = '-' ]
}

run_test "question by ?" t_question_last_line
run_test "awaiting-user marker" t_question_marker
run_test "transcript and blocked" t_assistant_extract
run_test "Plan: parsing" t_parse_plan

t_standing_request() {
  TASK=''; WAITING='-'
  BOARD_WS_STANDING=1
  board_parse_prompt '[DEV REQUEST]
Plan: ~/.claude/plans/foo.md'
  check "standing agent sends a request: wait=Developer" [ "$BOARD_WAIT" = Developer ]
}

run_test "standing wait=Developer" t_standing_request

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]