#!/usr/bin/env bash
# PreToolUse(Bash): guard `git push`.
#   - deny --force / -f / +refspec everywhere (--force-with-lease is allowed);
#   - in repos under PROJECT_ROOT deny any push whose target is one of PROTECTED_BRANCHES
#     (agent-sync.env, default "main master"), including a plain `git push` while on such a branch.
# Pairs with gh-merge-protected-base.sh. Test: git-push-guard.test.sh
set -u
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done
_here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
for _l in "$_here/../../../bin/lib/project-env.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/project-env.sh"; do
  [ -f "$_l" ] && { . "$_l"; break; }
done
in=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$in")
cwd=$(jq -r '.cwd // "."' <<<"$in")
grep -qE '(^|[^a-z-])push([[:space:]]|$)' <<<"$cmd" || exit 0

ROOT="${PROJECT_ROOT%/}"
ROOT_REAL="$(cd "$ROOT" 2>/dev/null && pwd -P)"
deny() {
  jq -n --arg r "git-push-guard: $1" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}

while IFS= read -r seg; do
  read -ra w <<<"$(tr -d "\"'" <<<"$seg")"
  [ "${w[0]:-}" = git ] || continue
  dir="$cwd"; i=1
  while [ $i -lt ${#w[@]} ] && [[ "${w[$i]}" == -* ]]; do
    if [ "${w[$i]}" = -C ]; then
      i=$((i+1)); d="${w[$i]:-.}"
      [[ "$d" == /* ]] && dir="$d" || dir="$dir/$d"
    elif [[ "${w[$i]}" =~ ^(-c|--git-dir|--work-tree)$ ]]; then i=$((i+1)); fi
    i=$((i+1))
  done
  [ "${w[$i]:-}" = push ] || continue

  force=0; pos=()
  for t in "${w[@]:$((i+1))}"; do
    case "$t" in
      --force-with-lease*|--force-if-includes) ;;
      --force) force=1 ;;
      --*) ;;
      -*) [[ "$t" == *f* ]] && force=1 ;;
      *) pos+=("$t") ;;
    esac
  done

  cur=$(git -C "$dir" branch --show-current 2>/dev/null)
  targets=()
  for r in "${pos[@]:1}"; do
    [[ "$r" == +* ]] && force=1
    r="${r#+}"; dst="${r##*:}"; dst="${dst#refs/heads/}"
    [ "$dst" = HEAD ] && dst="$cur"
    targets+=("$dst")
  done
  [ ${#targets[@]} -eq 0 ] && targets=("$cur")

  [ $force -eq 1 ] && deny "force push is blocked. Use --force-with-lease on your own feature branch, or ask the user."

  real=$(cd "$dir" 2>/dev/null && pwd -P)
  if [ -n "$real" ] && { [ "$real" = "$ROOT" ] || [[ "$real" == "$ROOT"/* ]] || [ "$real" = "$ROOT_REAL" ] || [[ "$real" == "$ROOT_REAL"/* ]]; }; then
    for t in "${targets[@]}"; do
      for b in $PROTECTED_BRANCHES; do
        [ "$t" = "$b" ] && deny "direct push to protected branch '$t' is blocked. Push a feature branch and open a PR."
      done
    done
  fi
done < <(tr ';&|' '\n\n\n' <<<"$cmd")
exit 0
