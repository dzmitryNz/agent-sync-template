#!/usr/bin/env bash
# Tests for repeat-call-guard.sh. Run: ~/.claude/hooks/repeat-call-guard.test.sh
set -uo pipefail
HOOK="$(dirname "$(readlink -f "$0")")/repeat-call-guard.sh"
export REPEAT_GUARD_DIR; REPEAT_GUARD_DIR="$(mktemp -d)"
trap 'rm -rf "$REPEAT_GUARD_DIR"' EXIT
fail=0

call() { # $1=session $2=tool $3=input-json ; prints "warn" or "quiet"
  local out
  out="$(jq -n --arg s "$1" --arg t "$2" --argjson i "$3" '{session_id:$s,tool_name:$t,tool_input:$i}' | "$HOOK")"
  if [[ -n "$(jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$out" 2>/dev/null)" ]]; then echo warn; else echo quiet; fi
}
expect() { # $1=expected $2=name $3=actual
  if [[ "$3" == "$1" ]]; then echo "ok   $2"; else echo "FAIL $2 (expected $1, got $3)"; fail=1; fi
}
B='{"command":"npm test"}'

expect quiet "1st call" "$(call s1 Bash "$B")"
expect quiet "2nd call" "$(call s1 Bash "$B")"
expect warn  "3rd identical call warns" "$(call s1 Bash "$B")"
expect quiet "other session is separate" "$(call s2 Bash "$B")"
expect quiet "different input" "$(call s1 Bash '{"command":"npm run lint"}')"

for i in 1 2 3; do r="$(call s3 TaskOutput '{"task_id":"a"}')"; done
expect quiet "polling tool exempt" "$r"

# identical calls spread out beyond the 10-call window do not warn
call s4 Bash "$B" >/dev/null
for i in $(seq 1 10); do call s4 Bash "{\"command\":\"echo $i\"}" >/dev/null; done
call s4 Bash "$B" >/dev/null
for i in $(seq 11 20); do call s4 Bash "{\"command\":\"echo $i\"}" >/dev/null; done
expect quiet "outside window" "$(call s4 Bash "$B")"

exit $fail
