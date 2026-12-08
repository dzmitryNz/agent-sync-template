#!/usr/bin/env bash
# PreToolUse(Bash): deny `gh pr merge` when the PR base is one of PROTECTED_BRANCHES (agent-sync.env, default "main master").
# Pairs with git-push-guard.sh and the allow rule Bash(gh pr merge:*): merges into any other branch run without a prompt.
# Fails closed: if the base cannot be read, the merge is denied.
set -u
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done
_here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
for _l in "$_here/../../../bin/lib/project-env.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/project-env.sh"; do
  [ -f "$_l" ] && { . "$_l"; break; }
done
in=$(cat)
cmd=$(jq -r ".tool_input.command // \"\"" <<<"$in")
cd "$(jq -r ".cwd // \".\"" <<<"$in")" 2>/dev/null || true
grep -qE '(^|[;&|[:space:]])gh[[:space:]]+pr[[:space:]]+merge([[:space:]]|$)' <<<"$cmd" || exit 0

deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}

[ "$(grep -oE 'gh[[:space:]]+pr[[:space:]]+merge' <<<"$cmd" | wc -l)" -eq 1 ] || deny "One gh pr merge per command, so the base can be checked."
args=$(sed -E 's/.*gh[[:space:]]+pr[[:space:]]+merge//; s/[;&|].*//' <<<"$cmd")
pr=$(grep -oE '(^|[[:space:]])(https://github\.com/[^[:space:]]+/pull/)?[0-9]+([[:space:]]|$)' <<<"$args" | head -1 | tr -d '[:space:]')
repo=$(grep -oE '(-R|--repo)[[:space:]=]+[^[:space:]]+' <<<"$args" | head -1 | sed -E 's/^(-R|--repo)[[:space:]=]+//')
[ -n "$pr" ] || deny "gh pr merge needs an explicit PR number or URL, so the base can be checked."

base=$(gh pr view "$pr" ${repo:+--repo "$repo"} --json baseRefName --jq .baseRefName 2>/dev/null)
[ -n "$base" ] || deny "Could not read the base branch of PR $pr${repo:+ in $repo}; pass --repo owner/name."
for b in $PROTECTED_BRANCHES; do
  [ "$base" = "$b" ] && deny "PR $pr targets protected branch '$base': the user merges it."
done
exit 0
