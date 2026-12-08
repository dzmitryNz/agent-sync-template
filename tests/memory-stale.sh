#!/usr/bin/env bash
# Tests for bin/memory-stale.sh: marks memories whose named paths/scripts no longer exist.
set -uo pipefail

. "$(cd "$(dirname "$0")/.." && pwd)/bin/lib/compat.sh" || exit 1
SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/bin/memory-stale.sh"
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf '  FAIL  %s\n     %s\n' "$1" "${2:-}"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else fail "$d" "not met: $*"; fi; }

setup() {
  TMP="$(mktemp -d)"
  export HOME="$TMP/home" PROJECT_ROOT="$TMP/proj" PROJECT_CREDS_DIR="$TMP/proj-creds" PROJECT_BASE_BRANCH=main
  MEM="$TMP/mem"
  mkdir -p "$HOME/.agent-sync/bin" "$HOME/.agent-sync/store/.claude/plans" "$PROJECT_ROOT/repoA/src" "$PROJECT_ROOT/repoA/.git" "$MEM/domain/repoA"
  ln -s "$HOME/.agent-sync/store/.claude" "$HOME/.claude"
  : > "$HOME/.agent-sync/bin/present.sh"
  : > "$HOME/.claude/plans/real.md"
  : > "$PROJECT_ROOT/repoA/src/a.ts"
  printf -- '- [Note](note.md) — hook\n- [Other](other.md) — x\n' > "$MEM/MEMORY.md"
}
teardown() { rm -rf "$TMP"; }
run_test() { printf '%s\n' "$1"; setup; "$2"; teardown; }

mem() { # mem <relpath> <body>
  mkdir -p "$(dirname "$MEM/$1")"
  printf -- '---\nname: %s\ndescription: d\nmetadata:\n  type: project\n---\n\n%s\n' \
    "$(basename "$1" .md)" "$2" > "$MEM/$1"
}
not_in() { ! grep -q "$1" <<<"$2"; }

t_all_present_silent() {
  mem note.md 'Use `~/.claude/plans/real.md`, `present.sh` and `repoA/src/a.ts`.'
  local out; out="$("$SCRIPT" "$MEM")"; local rc=$?
  check "exit 0" test "$rc" -eq 0
  check "no report" test -z "$out"
}

t_report_without_mark() {
  mem note.md 'Run `~/.agent-sync/bin/gone.sh` then `missing.sh`.'
  local before; before="$(cat "$MEM/note.md")"
  local out; out="$("$SCRIPT" "$MEM")"
  check "names the memory" grep -q 'note.md' <<<"$out"
  check "names the missing path" grep -q 'gone.sh' <<<"$out"
  check "names the missing script" grep -q 'missing.sh' <<<"$out"
  check "file unchanged without --mark" test "$before" = "$(cat "$MEM/note.md")"
}

t_mark_and_unmark() {
  mem note.md 'See `~/.claude/plans/gone.md`.'
  "$SCRIPT" --mark "$MEM" >/dev/null
  check "stale line in metadata" sh -c "sed -n '2,/^---\$/p' '$MEM/note.md' | grep -q '^  stale: \".*~/.claude/plans/gone.md'"
  check "index line marked" grep -q '^- \[Note\](note.md) — hook \[stale\]$' "$MEM/MEMORY.md"
  check "other index line untouched" grep -q '^- \[Other\](other.md) — x$' "$MEM/MEMORY.md"
  check "body kept" grep -q 'See `~/.claude/plans/gone.md`.' "$MEM/note.md"
  "$SCRIPT" --mark "$MEM" >/dev/null
  check "idempotent: one stale line" test "$(grep -c 'stale:' "$MEM/note.md")" -eq 1
  check "idempotent: one suffix" test "$(grep -o '\[stale\]' "$MEM/MEMORY.md" | wc -l)" -eq 1

  : > "$HOME/.claude/plans/gone.md"
  "$SCRIPT" --mark "$MEM" >/dev/null
  check "stale line removed when ref is back" sh -c "! grep -q 'stale:' '$MEM/note.md'"
  check "index suffix removed" grep -q '^- \[Note\](note.md) — hook$' "$MEM/MEMORY.md"
}

t_repo_paths() {
  mem note.md 'Code in `repoA/src/gone.ts` and `docs/unknown.md` and `norepo/x.ts`.'
  local out; out="$("$SCRIPT" "$MEM")"
  check "missing file in known repo reported" grep -q 'repoA/src/gone.ts' <<<"$out"
  check "path without repo prefix ignored" not_in 'docs/unknown.md' "$out"
  check "unknown first dir ignored" not_in 'norepo' "$out"
}

t_domain_note_relative() {
  mem domain/repoA/n.md 'See `src/a.ts:42` and `src/b.ts:7`.'
  local out; out="$("$SCRIPT" "$MEM")"
  check "existing file:line not reported" not_in 'src/a.ts' "$out"
  check "missing file:line reported" grep -q 'src/b.ts' <<<"$out"
}

t_placeholders_skipped() {
  mem note.md 'Ignore `~/.cache/<host>.status`, `/tmp/x.log`, `~/*.md`, `$HOME/y`, `/clear`, `/`, `https://e.com/a`.'
  local out; out="$("$SCRIPT" "$MEM")"
  check "nothing reported" test -z "$out"
}

t_skips_index_and_archive() {
  mkdir -p "$MEM/archive"
  mem archive/old.md 'Was `~/.claude/plans/gone.md`.'
  printf -- '- [X](x.md) — `~/.claude/plans/gone.md`\n' >> "$MEM/MEMORY.md"
  local out; out="$("$SCRIPT" "$MEM")"
  check "archive and index ignored" test -z "$out"
}

t_no_metadata_block() {
  printf -- '---\nname: bare\ndescription: d\n---\n\nSee `~/.claude/plans/gone.md`.\n' > "$MEM/bare.md"
  "$SCRIPT" --mark "$MEM" >/dev/null
  check "metadata block added" sh -c "sed -n '2,/^---\$/p' '$MEM/bare.md' | grep -q '^metadata:\$'"
  check "stale under it" sh -c "sed -n '2,/^---\$/p' '$MEM/bare.md' | grep -q '^  stale: '"
}

t_symlinked_memdir() {
  mem note.md 'See `~/.claude/plans/gone.md`.'
  ln -s "$MEM" "$TMP/link"
  local out; out="$("$SCRIPT" "$TMP/link")"
  check "follows the symlinked dir" grep -q 'note.md: missing ~/.claude/plans/gone.md' <<<"$out"
}

t_host_specific_skipped() {
  mkdir -p "$PROJECT_ROOT/.claude" "$PROJECT_ROOT/img" "$PROJECT_ROOT/admin/.git" "$MEM/domain/admin"
  : > "$MEM/domain/admin/split.md"
  mem domain/repoA/x.md 'Skip `~/.ssh/id_x`, `/mnt/nas/y`, `/home/other/z`, `/health/ready`, `repoA/.env.develop`, `.claude/settings.json`, `img/x:latest`, `repoA/.../b.ts`, `./.env`, `.env.staging`; domain link `admin/split.md`.'
  local out; out="$("$SCRIPT" "$MEM")"
  check "nothing reported" test -z "$out"
}

t_script_in_creds() {
  mkdir -p "$PROJECT_CREDS_DIR"; : > "$PROJECT_CREDS_DIR/wrap-x.sh"
  mem note.md 'Wrapper `wrap-x.sh`.'
  local out; out="$("$SCRIPT" "$MEM")"
  check "script in the creds dir found" test -z "$out"
}

t_repo_file_on_origin_only() {
  local r="$PROJECT_ROOT/repoB"
  git init -q -b main "$r"; mkdir -p "$r/src/inc"; : > "$r/src/inc/c.ts"
  git -C "$r" add -A; git -C "$r" -c user.email=t@t -c user.name=t commit -qm c
  git -C "$r" update-ref refs/remotes/origin/main HEAD
  git -C "$r" rm -q -r src/inc; git -C "$r" -c user.email=t@t -c user.name=t commit -qm rm
  mem note.md 'Code in `repoB/src/inc/` and `repoB/src/inc/c.ts:3` and `repoB/src/gone.ts`.'
  local out; out="$("$SCRIPT" "$MEM")"
  check "dir on origin/main not reported" not_in 'repoB/src/inc/,' "$out"
  check "file on origin/main not reported" not_in 'c.ts' "$out"
  check "file missing everywhere reported" grep -q 'repoB/src/gone.ts' <<<"$out"
}

run_test "all refs present: silent"           t_all_present_silent
run_test "report only without --mark"         t_report_without_mark
run_test "--mark sets and clears stale"       t_mark_and_unmark
run_test "repo-prefixed paths"                t_repo_paths
run_test "domain note: repo-relative paths"   t_domain_note_relative
run_test "placeholders and URLs skipped"      t_placeholders_skipped
run_test "MEMORY.md and archive/ skipped"     t_skips_index_and_archive
run_test "memory without metadata block"      t_no_metadata_block
run_test "memdir given as a symlink"           t_symlinked_memdir
run_test "host-specific and ambiguous refs skipped" t_host_specific_skipped
run_test "script in the creds dir"                t_script_in_creds
run_test "repo path only on origin/main"     t_repo_file_on_origin_only

printf '\ntotal: %d ok, %d FAIL\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
