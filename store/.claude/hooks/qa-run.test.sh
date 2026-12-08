#!/usr/bin/env bash
# Tests for qa-run.sh. Run: ./qa-run.test.sh
set -uo pipefail

SCRIPT="$(dirname "$(readlink -f "$0")")/qa-run.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0

check() { # $1=name $2=condition result (0/1)
  if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi
}
has() { grep -qF -- "$2" <<<"$1"; }

# fake_wt <dir> <branch> <scripts-json>: git repo with origin, branch and package.json
fake_wt() {
  local d=$1
  mkdir -p "$d/node_modules"
  git -C "$d" init -q -b "$2"
  git -C "$d" remote add origin https://github.com/acme/acme-api.git
  jq -n --argjson s "$3" '{name:"x",scripts:$s}' >"$d/package.json"
}

green='{"type-check":"echo tsc ok","lint":"echo lint ok","test:unit":"echo \"Tests:       12 passed, 12 total\""}'
red_jest='printf "FAIL src/a.test.ts\n  ● Suite A › does x\n\n    expected 1 received 2\n\nPASS src/b.test.ts\nTests:       1 failed, 11 passed, 12 total\n"; exit 1'
red_tsc='printf "src/x.ts(3,5): error TS2322: Type string is not number.\nFound 1 error.\n"; exit 2'

# 1. all green -> one line OK, exit 0
fake_wt "$tmp/g" feat/green "$green"
out=$(QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/g"); rc=$?
check "green exit 0" $(( rc != 0 ))
check "green header" "$(has "$out" '[QA RUN] acme-api · feat/green · OK'; echo $?)"
check "green counts" "$(has "$out" 'unit: ok (12 passed, 12 total)'; echo $?)"

# 2. jest + tsc red -> FAIL, failed test names, tsc error line, exit 1
fake_wt "$tmp/r" feat/red "$(jq -n --arg j "$red_jest" --arg t "$red_tsc" '{"type-check":$t,"lint":"echo ok","test:unit":$j}')"
out=$(QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/r"); rc=$?
check "red exit 1" $(( rc != 1 ))
check "red header" "$(has "$out" '[QA RUN] acme-api · feat/red · FAIL'; echo $?)"
check "red jest file" "$(has "$out" 'FAIL src/a.test.ts'; echo $?)"
check "red jest case" "$(has "$out" '● Suite A › does x'; echo $?)"
check "red jest summary" "$(has "$out" '1 failed, 11 passed, 12 total'; echo $?)"
check "red tsc line" "$(has "$out" 'error TS2322'; echo $?)"
check "red no PASS noise" "$(! has "$out" 'PASS src/b.test.ts'; echo $?)"
check "red log path" "$(has "$out" "Logs: $tmp/logs/"; echo $?)"

# 2b. jest repeats failures in "Summary of all failing tests" -> each line once
dup='printf "FAIL src/a.test.ts\n  ● A › x\n\nSummary of all failing tests\nFAIL src/a.test.ts\n  ● A › x\n"; exit 1'
fake_wt "$tmp/u" feat/dup "$(jq -n --arg j "$dup" '{"test:unit":$j}')"
out=$(QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/u" --suites unit)
check "dedupe" "$(( $(grep -c '● A › x' <<<"$out") != 1 ))"

# 3. long output is capped
big='for i in $(seq 1 500); do echo "FAIL src/t$i.test.ts"; done; exit 1'
fake_wt "$tmp/b" feat/big "$(jq -n --arg j "$big" '{"test:unit":$j}')"
out=$(QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/b" --suites unit)
check "cap lines" "$(( $(wc -l <<<"$out") > 40 ))"
check "cap marker" "$(has "$out" 'more lines in log'; echo $?)"

# 4. missing node_modules -> environment FAIL, nothing run
fake_wt "$tmp/n" feat/nomods "$green"; rmdir "$tmp/n/node_modules"
out=$(QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/n"); rc=$?
check "no node_modules exit 1" $(( rc != 1 ))
check "no node_modules msg" "$(has "$out" 'environment: node_modules missing'; echo $?)"

# 5. suite without a script is skipped, not failed; `test` with db:init is not taken as unit
fake_wt "$tmp/s" feat/skip '{"lint":"echo ok","test":"npm run test:db:init && jest"}'
out=$(QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/s"); rc=$?
check "skip exit 0" $(( rc != 0 ))
check "skip type-check" "$(has "$out" 'type-check: skip (no script)'; echo $?)"
check "skip unit" "$(has "$out" 'unit: skip (no script)'; echo $?)"

# 6. --to sends the same text via QA_RUN_SEND
printf '#!/bin/sh\necho "$1" >"%s/sent.pane"; cat >"%s/sent.msg"\n' "$tmp" "$tmp" >"$tmp/send.sh"; chmod +x "$tmp/send.sh"
out=$(QA_RUN_LOG_DIR="$tmp/logs" QA_RUN_SEND="$tmp/send.sh" "$SCRIPT" "$tmp/g" --to w7:p2)
check "send pane" "$( [ "$(cat "$tmp/sent.pane" 2>/dev/null)" = w7:p2 ]; echo $?)"
check "send text" "$( [ "$(cat "$tmp/sent.msg" 2>/dev/null)" = "$out" ]; echo $?)"

# 7. detached HEAD -> branch shown as detached@<sha>
fake_wt "$tmp/d" feat/x '{"lint":"echo ok"}'
git -C "$tmp/d" -c user.email=t@t -c user.name=t commit -q --allow-empty -m x
git -C "$tmp/d" checkout -q --detach
out=$(QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/d" --suites lint)
check "detached" "$(has "$out" '· detached@'; echo $?)"

# 8. usage errors
QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" >/dev/null 2>&1; check "no args exit 2" $(( $? != 2 ))
QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/g" --suites bogus >/dev/null 2>&1; check "bad suite exit 2" $(( $? != 2 ))

# 9. --paths are passed to test suites only, comma-separated
fake_wt "$tmp/p" feat/paths '{"lint":"echo LINTARGS:","test:unit":"echo UNITARGS:"}'
QA_RUN_LOG_DIR="$tmp/plogs" "$SCRIPT" "$tmp/p" --suites lint,unit --paths src/a.test.ts,src/b.test.ts >/dev/null
check "paths to unit" "$(grep -qF 'UNITARGS: src/a.test.ts src/b.test.ts' "$tmp/plogs/unit.log"; echo $?)"
check "no paths to lint" "$(grep -qxF 'LINTARGS:' "$tmp/plogs/lint.log"; echo $?)"

# 10. <suite>.failed lists "file<TAB>case" (deduped); file alone when no case lines
QA_RUN_LOG_DIR="$tmp/flogs" "$SCRIPT" "$tmp/u" --suites unit >/dev/null
check "failed file+case" "$( [ "$(cat "$tmp/flogs/unit.failed")" = "$(printf 'src/a.test.ts\tA › x')" ]; echo $?)"
nocase='printf "FAIL src/c.test.ts (1.2 s)\n  ● Test suite failed to run\n\n    Cannot find module x\n"; exit 1'
fake_wt "$tmp/c" feat/nocase "$(jq -n --arg j "$nocase" '{"test:unit":$j}')"
QA_RUN_LOG_DIR="$tmp/clogs" "$SCRIPT" "$tmp/c" --suites unit >/dev/null
check "failed file only" "$( [ "$(cat "$tmp/clogs/unit.failed")" = "src/c.test.ts" ]; echo $?)"
QA_RUN_LOG_DIR="$tmp/glogs" "$SCRIPT" "$tmp/g" >/dev/null
check "green empty failed" "$( [ -f "$tmp/glogs/unit.failed" ] && [ ! -s "$tmp/glogs/unit.failed" ]; echo $?)"

# 11. a hung suite is killed at the timeout (whole process tree), reported as TIMEOUT, next suite runs
fake_wt "$tmp/h" feat/hang '{"test:unit":"echo started; sleep 47.5","lint":"echo lint ok"}'
t0=$(date +%s)
out=$(QA_RUN_LOG_DIR="$tmp/hlogs" QA_RUN_TIMEOUT=2 "$SCRIPT" "$tmp/h" --suites unit,lint); rc=$?
check "timeout exit 1" $(( rc != 1 ))
check "timeout fast" $(( $(date +%s) - t0 > 15 ))
check "timeout line" "$(has "$out" 'unit: TIMEOUT after 2s'; echo $?)"
check "timeout last output" "$(has "$out" 'started'; echo $?)"
check "timeout next suite runs" "$(has "$out" 'lint: ok'; echo $?)"
check "timeout tree killed" "$(! pgrep -f 'sleep 4[7][.]5' >/dev/null; echo $?)"

# 12. --timeout flag overrides the default; bad value is a usage error
out=$(QA_RUN_LOG_DIR="$tmp/hlogs" "$SCRIPT" "$tmp/h" --suites unit --timeout 1)
check "timeout flag" "$(has "$out" 'unit: TIMEOUT after 1s'; echo $?)"
QA_RUN_LOG_DIR="$tmp/logs" "$SCRIPT" "$tmp/g" --timeout x >/dev/null 2>&1; check "bad timeout exit 2" $(( $? != 2 ))

exit $fail
