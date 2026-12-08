#!/usr/bin/env bash
# Tests for question-guard-stop.sh: a reply ending with a plain question must be rewritten with the
# AGENTS.md "❓ Question" block. Run: ~/.claude/hooks/question-guard-stop.test.sh
set -uo pipefail
HOOK="$(dirname "$(readlink -f "$0")")/question-guard-stop.sh"
fail=0

run() { # $1=last message  $2=stop_hook_active (true|false)
  jq -n --arg m "$1" --argjson a "${2:-false}" \
    '{hook_event_name:"Stop",last_assistant_message:$m,stop_hook_active:$a}' \
    | "$HOOK" 2>/dev/null | jq -r '.decision' 2>/dev/null | grep . || echo pass
}
expect() { # $1=expected $2=name $3=actual
  if [[ "$3" == "$1" ]]; then echo "ok   $2"; else echo "FAIL $2 (expected $1, got $3)"; fail=1; fi
}

BLOCK='Fixed it.

---

[awaiting-user]

**❓ Question**

Push it?

---'

expect block "plain question at the end -> block" "$(run 'Notes: jq is broken.
Fix the jq bug in build.sh now?')"
expect block "bold question at the end -> block" "$(run 'Done.
**Run daemon-reload?**')"
expect pass  "awaiting-user block -> pass" "$(run "$BLOCK")"
expect pass  "no question -> pass" "$(run 'All merged.
[TASK DONE] Feature shipped.')"
expect pass  "question mid-text, statement at the end -> pass" "$(run 'Why did it fail?
Because the index was stale.')"
expect pass  "already blocked once (stop_hook_active) -> pass" "$(run 'Push it now?' true)"
expect pass  "empty message -> pass" "$(run '')"

exit $fail
