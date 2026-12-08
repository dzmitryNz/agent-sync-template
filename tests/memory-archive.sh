#!/usr/bin/env bash
# Tests for bin/memory-archive.sh: a replaced or wrong memory moves to archive/, never deleted.
set -uo pipefail

. "$(cd "$(dirname "$0")/.." && pwd)/bin/lib/compat.sh" || exit 1
SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/bin/memory-archive.sh"
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n     %s\n' "$1" "${2:-}"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else fail "$d" "not met: $*"; fi; }

setup() {
  TMP="$(mktemp -d)"; MEM="$TMP/mem"; mkdir -p "$MEM"
  for n in old new other; do
    printf -- '---\nname: %s\ndescription: d\nmetadata:\n  type: project\n---\n\nbody %s\n' "$n" "$n" > "$MEM/$n.md"
  done
  printf 'see [[old]]\n' >> "$MEM/other.md"
  printf -- '- [Old](old.md) — o\n- [New](new.md) — n\n- [Other](other.md) — x\n' > "$MEM/MEMORY.md"
}
teardown() { rm -rf "$TMP"; }
run_test() { printf '%s\n' "$1"; setup; "$2"; teardown; }
fm_has() { sed -n '2,/^---$/p' "$1" | grep -q "$2"; }

t_superseded() {
  local out; out="$("$SCRIPT" --dir "$MEM" old new)"; local rc=$?
  check "exit 0" test "$rc" -eq 0
  check "old moved to archive/" test -f "$MEM/archive/old.md" -a ! -e "$MEM/old.md"
  check "archived date" fm_has "$MEM/archive/old.md" "^  archived: $(date +%F)\$"
  check "superseded_by" fm_has "$MEM/archive/old.md" '^  superseded_by: new$'
  check "new gets supersedes" fm_has "$MEM/new.md" '^  supersedes: old$'
  check "old body kept" grep -q 'body old' "$MEM/archive/old.md"
  check "old index line dropped" sh -c "! grep -q '(old.md)' '$MEM/MEMORY.md'"
  check "other index lines kept" test "$(wc -l < "$MEM/MEMORY.md")" -eq 2
  check "lists files linking [[old]]" grep -q 'other.md' <<<"$out"
}

t_wrong_with_reason() {
  "$SCRIPT" --dir "$MEM" old --reason "turned out wrong" >/dev/null
  check "archived" test -f "$MEM/archive/old.md"
  check "reason recorded" fm_has "$MEM/archive/old.md" '^  reason: "turned out wrong"$'
  check "no superseded_by" sh -c "! grep -q superseded_by '$MEM/archive/old.md'"
}

t_needs_new_or_reason() {
  "$SCRIPT" --dir "$MEM" old >/dev/null 2>&1; local rc=$?
  check "refuses without new or --reason" test "$rc" -ne 0
  check "nothing moved" test -f "$MEM/old.md"
}

t_missing_old() {
  "$SCRIPT" --dir "$MEM" nope new >/dev/null 2>&1; local rc=$?
  check "non-zero exit" test "$rc" -ne 0
  check "index untouched" test "$(wc -l < "$MEM/MEMORY.md")" -eq 3
}

t_missing_new() {
  "$SCRIPT" --dir "$MEM" old nope >/dev/null 2>&1; local rc=$?
  check "non-zero exit when new is missing" test "$rc" -ne 0
  check "old stays" test -f "$MEM/old.md"
}

run_test "superseded by a new memory"  t_superseded
run_test "wrong memory with a reason"  t_wrong_with_reason
run_test "needs new or --reason"       t_needs_new_or_reason
run_test "unknown old memory"          t_missing_old
run_test "unknown new memory"          t_missing_new

printf '\ntotal: %d ok, %d FAIL\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
