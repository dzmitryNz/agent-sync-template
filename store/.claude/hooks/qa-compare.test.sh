#!/usr/bin/env bash
# Tests for qa-compare.sh. Run: ./qa-compare.test.sh
set -uo pipefail

SCRIPT="$(dirname "$(readlink -f "$0")")/qa-compare.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export QA_RUN_LOG_DIR="$tmp/logs"
fail=0

check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
has() { grep -qF -- "$2" <<<"$1"; }
g() { git -C "$tmp/repo" -c user.email=t@t -c user.name=t "$@" >/dev/null 2>&1; }

# Fake jest: a test file fails if it contains BAD, or "needs X" and src/code.txt lacks X.
# Without args it runs all src/*.test.ts. Prints the args it got.
mkdir -p "$tmp/repo/src"; cd "$tmp/repo" || exit 1
cat >t.sh <<'EOF'
echo "ARGS: $*"
files="$*"; [ -n "$files" ] || files=$(ls src/*.test.ts)
rc=0
for f in $files; do
  need=$(sed -n 's/^needs //p' "$f")
  if grep -q BAD "$f" || { [ -n "$need" ] && ! grep -q "$need" src/code.txt; }; then
    printf 'FAIL %s\n  ● %s › case\n' "$f" "$(basename "$f" .test.ts)"; rc=1
  fi
done
exit $rc
EOF
echo '{"scripts":{"test:unit":"sh t.sh"}}' >package.json
echo node_modules >.gitignore
echo old >src/code.txt; echo BAD >src/old.test.ts; echo fine >src/ok.test.ts
git init -q -b develop; git remote add origin https://github.com/acme/acme-api.git
g add -A; g commit -m base
mkdir node_modules
git worktree add -q --detach "$tmp/base" develop; mkdir "$tmp/base/node_modules"
base_sha=$(git rev-parse --short develop)

# feat/x: ok.test.ts breaks, new failing file added -> regressions; old.test.ts pre-existing
g checkout -b feat/x; echo BAD >src/ok.test.ts; echo BAD >src/new.test.ts; g add -A; g commit -m x
out=$("$SCRIPT" "$tmp/repo" "$tmp/base"); rc=$?
check "x exit 1" $(( rc != 1 ))
check "x header" "$(has "$out" "[QA COMPARE] acme-api · feat/x vs detached@$base_sha · FAIL"; echo $?)"
check "x regression ok" "$(has "$out" 'regression: src/ok.test.ts › ok › case'; echo $?)"
check "x regression new" "$(has "$out" 'regression: src/new.test.ts › new › case'; echo $?)"
check "x pre-existing" "$(has "$out" 'pre-existing: src/old.test.ts › old › case'; echo $?)"
check "x base ran only failed files present in base" \
  "$(grep -qxF 'ARGS: src/ok.test.ts src/old.test.ts' "$QA_RUN_LOG_DIR/compare-repo/base/unit.log"; echo $?)"
check "x base clean" "$( [ -z "$(git -C "$tmp/base" status --porcelain)" ]; echo $?)"

# feat/y: nothing new broken -> OK with pre-existing listed
g checkout develop; g checkout -b feat/y; echo y >src/y.txt; g add -A; g commit -m y
out=$("$SCRIPT" "$tmp/repo" "$tmp/base"); rc=$?
check "y exit 0" $(( rc != 0 ))
check "y header OK" "$(has "$out" '· feat/y vs detached@'"$base_sha"' · OK'; echo $?)"
check "y pre-existing" "$(has "$out" 'pre-existing: src/old.test.ts › old › case'; echo $?)"

# feat/z: fix in code.txt + new test + changed existing test, both need the fix -> RED OK
g checkout develop; g checkout -b feat/z
echo fixed >>src/code.txt; echo 'needs fixed' >src/fix.test.ts; printf 'fine\nneeds fixed\n' >src/ok.test.ts
g add -A; g commit -m z
out=$("$SCRIPT" "$tmp/repo" "$tmp/base" --red); rc=$?
check "z exit 0" $(( rc != 0 ))
check "z header RED OK" "$(has "$out" '· feat/z vs detached@'"$base_sha"' · RED OK'; echo $?)"
check "z fix fails on base" "$(has "$out" 'fails on base: src/fix.test.ts'; echo $?)"
check "z ok fails on base" "$(has "$out" 'fails on base: src/ok.test.ts'; echo $?)"
check "z head ok" "$(has "$out" 'head: ok'; echo $?)"
check "z base restored" "$( [ -z "$(git -C "$tmp/base" status --porcelain)" ]; echo $?)"

# feat/w: new test does not need the fix -> passes on base -> RED FAIL
g checkout develop; g checkout -b feat/w; echo fine >src/weak.test.ts; g add -A; g commit -m w
out=$("$SCRIPT" "$tmp/repo" "$tmp/base" --red); rc=$?
check "w exit 1" $(( rc != 1 ))
check "w header RED FAIL" "$(has "$out" '· RED FAIL'; echo $?)"
check "w passes on base" "$(has "$out" 'passes on base (does not catch the bug): src/weak.test.ts'; echo $?)"
check "w base clean" "$( [ -z "$(git -C "$tmp/base" status --porcelain)" ]; echo $?)"

# feat/y has no changed tests -> RED FAIL with a reason
g checkout feat/y
out=$("$SCRIPT" "$tmp/repo" "$tmp/base" --red); rc=$?
check "no tests exit 1" $(( rc != 1 ))
check "no tests msg" "$(has "$out" 'red: no changed test files'; echo $?)"

# dirty base -> refuse, exit 2, file untouched
echo local >"$tmp/base/src/old.test.ts"
"$SCRIPT" "$tmp/repo" "$tmp/base" >/dev/null 2>&1; rc=$?
check "dirty base exit 2" $(( rc != 2 ))
check "dirty base untouched" "$( [ "$(cat "$tmp/base/src/old.test.ts")" = local ]; echo $?)"
git -C "$tmp/base" checkout -q -- .

# --to sends the report
printf '#!/bin/sh\necho "$1" >"%s/sent.pane"; cat >"%s/sent.msg"\n' "$tmp" "$tmp" >"$tmp/send.sh"; chmod +x "$tmp/send.sh"
g checkout feat/x
out=$(QA_RUN_SEND="$tmp/send.sh" "$SCRIPT" "$tmp/repo" "$tmp/base" --to w1:p1)
check "send pane" "$( [ "$(cat "$tmp/sent.pane" 2>/dev/null)" = w1:p1 ]; echo $?)"
check "send text" "$( [ -n "$out" ] && [ "$(cat "$tmp/sent.msg" 2>/dev/null)" = "$out" ]; echo $?)"

# usage
"$SCRIPT" "$tmp/repo" >/dev/null 2>&1; check "usage exit 2" $(( $? != 2 ))
"$SCRIPT" "$tmp/repo" "$tmp/base" --suites lint >/dev/null 2>&1; check "lint not comparable exit 2" $(( $? != 2 ))

exit $fail
