#!/usr/bin/env bash
# qa-run.sh <worktree> [--suites type-check,lint,unit] [--to <pane>]
# Runs the repo's npm scripts in a worktree and prints a short report:
#   [QA RUN] <repo> · <branch> · OK|FAIL + one line per suite; on failure only failed tests/errors.
# --to sends the same report to a herdr pane (via herdr-pane-send.sh). Exit: 0 OK, 1 FAIL, 2 usage.
# Full output: $QA_RUN_LOG_DIR (default ~/.cache/qa-run/<worktree>/<suite>.log).
# Each suite is killed (whole process tree) after --timeout / $QA_RUN_TIMEOUT seconds
# (default 2700 for integration, 900 otherwise): a hung jest must not block the QA chain.
set -uo pipefail
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done

usage() { echo "usage: qa-run.sh <worktree> [--suites type-check,lint,unit,integration] [--paths a.test.ts,b.test.ts] [--timeout <sec>] [--to <pane>]" >&2; exit 2; }
[ $# -ge 1 ] || usage
wt=$(cd "$1" 2>/dev/null && pwd) || usage; shift
suites="type-check,lint,unit" to="" paths="" limit=${QA_RUN_TIMEOUT:-}
while [ $# -gt 0 ]; do
  case "$1" in
    --suites)  [ $# -ge 2 ] || usage; suites=$2; shift 2 ;;
    --paths)   [ $# -ge 2 ] || usage; paths=${2//,/ }; shift 2 ;;
    --timeout) [ $# -ge 2 ] || usage; limit=$2; shift 2 ;;
    --to)      [ $# -ge 2 ] || usage; to=$2; shift 2 ;;
    *) usage ;;
  esac
done
[[ -z "$limit" || "$limit" =~ ^[1-9][0-9]*$ ]] || usage
for s in ${suites//,/ }; do
  case "$s" in type-check|lint|unit|integration) ;; *) usage ;; esac
done

MAX_LINES=15
send=${QA_RUN_SEND:-$HOME/.claude/hooks/herdr-pane-send.sh}
logs=${QA_RUN_LOG_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/qa-run/$(basename "$wt")}
mkdir -p "$logs"

repo=$(basename "$(git -C "$wt" remote get-url origin 2>/dev/null || echo "$wt")" .git)
branch=$(git -C "$wt" branch --show-current 2>/dev/null)
[ -n "$branch" ] || branch="detached@$(git -C "$wt" rev-parse --short HEAD 2>/dev/null || echo '?')"

script_for() { # suite -> npm script name, empty if none
  local has; has() { jq -e --arg k "$1" '.scripts[$k] // empty' "$wt/package.json" >/dev/null 2>&1; }
  case "$1" in
    type-check) for k in type-check typecheck; do has "$k" && { echo "$k"; return; }; done ;;
    lint) has lint && echo lint ;;
    integration) has test:integration && echo test:integration ;;
    unit)
      has test:unit && { echo test:unit; return; }
      has test && ! jq -r '.scripts.test' "$wt/package.json" | grep -qE 'db:init|integration' && echo test ;;
  esac
}

extract() { # suite log -> interesting lines
  case "$1" in
    type-check) grep -E 'error TS' "$2" ;;
    lint) grep -E '^(/|[[:alnum:]_.-]+/).*\.(t|j)sx?$|[[:space:]]error[[:space:]]|✖' "$2" ;;
    *) grep -E '^[[:space:]]*(FAIL|✗|×)[[:space:]]|^[[:space:]]*● ' "$2" | grep -v '● Console' ;;
  esac
}

# "file<TAB>case" per failed jest case; the file alone when it failed without cases
failed_list() {
  extract unit "$1" | sed 's/^[[:space:]]*//; s/ ([0-9.]* m\?s)$//' | awk '
    /^(FAIL|✗|×)[[:space:]]/ { sub(/^[^[:space:]]+[[:space:]]+/, ""); cur = $0
                               if (!(cur in seen)) { seen[cur] = 0; order[++n] = cur }; next }
    /^● / { c = substr($0, length("● ") + 1)
            if (cur == "" || c == "Test suite failed to run") next
            k = cur "\t" c; if (!(k in done)) { done[k] = 1; seen[cur]++; print k } }
    END { for (i = 1; i <= n; i++) if (!seen[order[i]]) print order[i] }'
}

report=() status=OK
if [ ! -d "$wt/node_modules" ]; then
  status=FAIL; report+=("environment: node_modules missing in $wt")
else
  for s in ${suites//,/ }; do
    name=$(script_for "$s")
    if [ -z "$name" ]; then report+=("$s: skip (no script)"); continue; fi
    log="$logs/$s.log" args=()
    case "$s" in unit|integration) [ -n "$paths" ] && read -ra args <<<"-- $paths" ;; esac
    secs=${limit:-$([ "$s" = integration ] && echo 2700 || echo 900)}
    (cd "$wt" && timeout -k 30 "$secs" npm run --silent "$name" "${args[@]}") >"$log" 2>&1; rc=$?
    case "$s" in unit|integration) failed_list "$log" >"$logs/$s.failed" ;; esac
    if [ $rc -eq 124 ] || [ $rc -eq 137 ]; then
      status=FAIL
      report+=("$s: TIMEOUT after ${secs}s (killed: hung or too slow; rerun with --paths to find the suite). Last output:")
      report+=("$(grep -v '^[[:space:]]*$' "$log" | tail -n 5 | sed 's/^[[:space:]]*/  /')")
      continue
    fi
    counts=$(grep -E '^[[:space:]]*Tests:?[[:space:]]' "$log" | tail -1 | sed -E 's/^[[:space:]]*Tests:?[[:space:]]+//; s/[[:space:]]+$//')
    if [ $rc -eq 0 ]; then
      report+=("$s: ok${counts:+ ($counts)}"); continue
    fi
    status=FAIL
    report+=("$s: FAIL (exit $rc${counts:+, $counts})")
    lines=$(extract "$s" "$log" | sed 's/^[[:space:]]*//; s/ ([0-9.]* m\?s)$//' | awk '!seen[$0]++')
    [ -n "$lines" ] || lines=$(grep -v '^[[:space:]]*$' "$log" | tail -n $MAX_LINES)
    total=$(wc -l <<<"$lines")
    report+=("$(head -n $MAX_LINES <<<"$lines" | sed 's/^[[:space:]]*/  /')")
    [ "$total" -gt $MAX_LINES ] && report+=("  … $((total - MAX_LINES)) more lines in log")
  done
fi

out=$(printf '[QA RUN] %s · %s · %s\n' "$repo" "$branch" "$status"; printf '%s\n' "${report[@]}")
[ "$status" = OK ] || out+=$'\n'"Logs: $logs/"
printf '%s\n' "$out"
[ -n "$to" ] && printf '%s' "$out" | "$send" "$to" >/dev/null
[ "$status" = OK ]
