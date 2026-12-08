#!/usr/bin/env bash
# Tests for sync-stuck-guard.sh, the UserPromptSubmit hook that tells the agent
# that agent-sync on this machine is stuck (merge conflict, rejected push).
set -uo pipefail

. "$(cd "$(dirname "$0")/.." && pwd)/bin/lib/compat.sh" || exit 1
GUARD="$(cd "$(dirname "$0")/.." && pwd)/bin/sync-stuck-guard.sh"
PASS=0; FAIL=0

ok()   { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n     %s\n' "$1" "${2:-}"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else fail "$d" "not met: $*"; fi; }

setup() {
  TMP="$(mktemp -d)"
  export HOME="$TMP/home"
  export XDG_CACHE_HOME="$TMP/cache"
  export XDG_RUNTIME_DIR="$TMP/run"
  mkdir -p "$HOME" "$XDG_CACHE_HOME/agent-sync" "$XDG_RUNTIME_DIR"
}
teardown() { rm -rf "$TMP"; }
run_test() { printf '%s\n' "$1"; setup; "$2"; teardown; }

stuck() { # stuck <since epoch> <files...>
  local since="$1"; shift
  { printf 'since=%s\n' "$since"; printf 'reason=%s\n' "merge conflict"
    local f; for f in "$@"; do printf 'file=%s\n' "$f"; done; } \
    > "$XDG_CACHE_HOME/agent-sync/sync-stuck"
}

fire() {
  jq -nc --arg s "${1:-sess-1}" '{hook_event_name:"UserPromptSubmit", session_id:$s}' \
    | "$GUARD" 2>/dev/null
}

t_silent_without_file() {
  local out; out="$(fire)"
  check "silent without sync-stuck" test -z "$out"
}

t_one_line_with_files() {
  stuck "$(( $(date +%s) - 7200 ))" store/.claude/AGENTS.md sessions/x/a.json
  local out; out="$(fire)"
  check "mentions agent-sync"   grep -q '\[agent-sync\]' <<<"$out"
  check "names the file"              grep -q 'store/.claude/AGENTS.md' <<<"$out"
  check "says since when" grep -qi 'since' <<<"$out"
  check "one line"              test "$(printf '%s\n' "$out" | wc -l)" -eq 1
}

t_quiet_window() {
  stuck "$(date +%s)" store/a.md
  fire >/dev/null
  local out; out="$(fire)"
  check "repeat in the same session is silent" test -z "$out"
  out="$(fire sess-2)"
  check "another session is warned" test -n "$out"
}

t_repeat_after_window() {
  stuck "$(date +%s)" store/a.md
  fire >/dev/null
  touch -d '30 minutes ago' "$XDG_RUNTIME_DIR"/agent-sync-stuck-warned-* 2>/dev/null
  local out; out="$(fire)"
  check "reminds again after the quiet window" test -n "$out"
}

t_broken_file() {
  printf 'garbage\n' > "$XDG_CACHE_HOME/agent-sync/sync-stuck"
  local out rc; out="$(fire)"; rc=$?
  check "exit 0" test "$rc" -eq 0
  check "still reports the stuck sync" grep -q '\[agent-sync\]' <<<"$out"
}

run_test "no sync-stuck: silent"          t_silent_without_file
run_test "one line with files and time" t_one_line_with_files
run_test "quiet window per session"            t_quiet_window
run_test "reminds after the quiet window"     t_repeat_after_window
run_test "a broken file does not break the hook"         t_broken_file

printf '\ntotal: %d ok, %d FAIL\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
