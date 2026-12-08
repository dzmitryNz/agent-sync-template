#!/usr/bin/env bash
# Tests for role-transcripts-clean.sh (cleanup of standing herdr role transcripts).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/bin/role-transcripts-clean.sh"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n     %s\n' "$1" "${2:-}"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else fail "$d" "failed: $*"; fi; }

setup() {
  TMP="$(mktemp -d)"
  export HOME="$TMP/home"
  export CLAUDE_PROJECTS="$HOME/.claude/projects"
  export CURSOR_PROJECTS="$HOME/.cursor/projects"
  export HISTORY_REMOTE="$TMP/server/claude"
  export ROLE_CLEAN_MIN_AGE_HOURS=0
  export ROLE_RE_FILE="$ROOT/bin/role-agent-prompts.ere"
  mkdir -p "$CLAUDE_PROJECTS/-proj" \
    "$CURSOR_PROJECTS/p/agent-transcripts/sess-qa" \
    "$HISTORY_REMOTE/-proj"
}

teardown() { rm -rf "$TMP"; }
run_test() { printf '%s\n' "$1"; setup; "$2"; teardown; }

claude_user() { # claude_user <file> <text>
  jq -nc --arg p "$2" '{type:"user", message:{role:"user", content:$p}}' >> "$1"
}
claude_asst() { jq -nc '{type:"assistant", message:{content:[{type:"text", text:"ok"}]}}' >> "$1"; }

t_dry_run_lists_role_keeps_work() {
  local role="$CLAUDE_PROJECTS/-proj/role-qa.jsonl"
  local work="$CLAUDE_PROJECTS/-proj/work.jsonl"
  : > "$role"; : > "$work"
  claude_user "$role" '[QA REQUEST] run unit'
  claude_asst "$role"
  claude_user "$work" 'fix the bug in create-order'
  claude_asst "$work"
  local out
  out="$("$SCRIPT" 2>/dev/null)"
  check "dry run sees QA" grep -q 'role-qa.jsonl' <<<"$out"
  check "dry run skips the ordinary one" test -z "$(grep 'work.jsonl' <<<"$out" || true)"
  check "files still there" test -f "$role" -a -f "$work"
}

t_apply_deletes_role_only() {
  local role="$CLAUDE_PROJECTS/-proj/role-rev.jsonl"
  local work="$CLAUDE_PROJECTS/-proj/work.jsonl"
  : > "$role"; : > "$work"
  claude_user "$role" '/agent-review'
  claude_user "$work" 'ordinary chat'
  "$SCRIPT" --apply >/dev/null 2>&1
  check "role transcript deleted" bash -c 'test ! -e "$0"' "$role"
  check "ordinary one kept" test -f "$work"
}

t_pasted_request() {
  local role="$CLAUDE_PROJECTS/-proj/pasted.jsonl"
  : > "$role"
  claude_user "$role" '<pasted_content id="x">
[DEV REQUEST] fix tests
</pasted_content>'
  local out
  out="$("$SCRIPT" 2>/dev/null)"
  check "pasted DEV REQUEST is a role" grep -q 'pasted.jsonl' <<<"$out"
}

t_skip_subagent() {
  local sub="$CLAUDE_PROJECTS/-proj/agent-abc.jsonl"
  : > "$sub"
  claude_user "$sub" '[QA REQUEST] nested'
  local out
  out="$("$SCRIPT" 2>/dev/null)"
  check "agent-*.jsonl not listed" test -z "$(grep 'agent-abc.jsonl' <<<"$out" || true)"
  check "subagent file kept" test -f "$sub"
}

t_cursor_transcript() {
  local tr="$CURSOR_PROJECTS/p/agent-transcripts/sess-qa/sess-qa.jsonl"
  jq -nc '{role:"user", message:{content:[{type:"text", text:"[QA REQUEST] suites: unit"}]}}' > "$tr"
  local out
  out="$("$SCRIPT" 2>/dev/null)"
  check "Cursor QA listed" grep -q 'sess-qa.jsonl' <<<"$out"
  "$SCRIPT" --apply >/dev/null 2>&1
  check "Cursor QA deleted" bash -c 'test ! -e "$0"' "$tr"
}

t_remote_apply() {
  local role="$CLAUDE_PROJECTS/-proj/role-db.jsonl"
  local rem="$HISTORY_REMOTE/-proj/role-db.jsonl"
  : > "$role"
  claude_user "$role" '[DB REQUEST] count rows'
  mkdir -p "$(dirname "$rem")"
  cp "$role" "$rem"
  "$SCRIPT" --apply --remote >/dev/null 2>&1
  check "deleted locally" bash -c 'test ! -e "$0"' "$role"
  check "deleted on the server" bash -c 'test ! -e "$0"' "$rem"
}

t_min_age_skips_fresh() {
  local role="$CLAUDE_PROJECTS/-proj/fresh.jsonl"
  : > "$role"
  claude_user "$role" '[LOGS REQUEST] find 503'
  export ROLE_CLEAN_MIN_AGE_HOURS=24
  local out err
  out="$("$SCRIPT" 2>"$TMP/err")"
  err=$(cat "$TMP/err")
  check "fresh one not listed" test -z "$(grep 'fresh.jsonl' <<<"$out" || true)"
  check "young counter" grep -q 'skipped young' <<<"$err"
  check "file kept" test -f "$role"
}

t_older_than_days() {
  local old="$CLAUDE_PROJECTS/-proj/old.jsonl"
  local young="$CLAUDE_PROJECTS/-proj/young.jsonl"
  : > "$old"; : > "$young"
  claude_user "$old" '[QA REQUEST] old'
  claude_user "$young" '[QA REQUEST] young'
  touch -d '20 days ago' "$old"
  unset ROLE_CLEAN_MIN_AGE_HOURS
  local out
  out="$("$SCRIPT" --older-than-days 14 2>/dev/null)"
  check "old one listed" grep -q 'old.jsonl' <<<"$out"
  check "young one not listed" test -z "$(grep 'young.jsonl' <<<"$out" || true)"
}

run_test "dry run: role yes, work no" t_dry_run_lists_role_keeps_work
run_test "apply deletes only the role"     t_apply_deletes_role_only
run_test "pasted [DEV REQUEST]"          t_pasted_request
run_test "subagent agent-* skipped"      t_skip_subagent
run_test "Cursor agent-transcripts"      t_cursor_transcript
run_test "apply --remote"                t_remote_apply
run_test "min-age skips fresh ones"     t_min_age_skips_fresh
run_test "--older-than-days 14"          t_older_than_days

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
