#!/usr/bin/env bash
# PreToolUse(Bash): a [DEV RESULT] sent through herdr-pane-send that names a PR must carry
# the "Claim check" line (agent-developer step 7). A retro found the line was missing in
# ~half of the results, while review findings on PR body / stale comments drop when it runs.
# No push in this round -> write "Claim check: n/a (no push)".
set -u
cmd=$(jq -r '.tool_input.command // empty' 2>/dev/null)
case "$cmd" in *herdr-pane-send*) ;; *) exit 0 ;; esac
grep -qF '[DEV RESULT]' <<<"$cmd" || exit 0
grep -qiE 'PR[[:space:]]*#[0-9]+|/pull/[0-9]+' <<<"$cmd" || exit 0
grep -qiE 'claim[ -]?check' <<<"$cmd" && exit 0
jq -n --arg r 'dev-result-claim-check: this [DEV RESULT] names a PR but has no "Claim check" line. Run the claim check (agent-developer step 7: fresh sonnet Agent checks PR body, QA steps, nearby comments and changed tests against HEAD), fix what it finds, then add "Claim check: N found, fixed". If nothing was pushed in this round, add "Claim check: n/a (no push)".' \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
