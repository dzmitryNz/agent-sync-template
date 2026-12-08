#!/usr/bin/env bash
# Tests for git-push-guard.sh. Run: ~/.claude/hooks/git-push-guard.test.sh
set -uo pipefail
HOOK="$(dirname "$(readlink -f "$0")")/git-push-guard.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
export PROJECT_ROOT="$TMP/proj" PROTECTED_BRANCHES="main master develop"

new_repo() { # $1=path under TMP $2=branch
  local d="$TMP/$1"
  git init -q -b "$2" "$d"
  git -C "$d" config user.email t@t; git -C "$d" config user.name t
  git -C "$d" commit -q --allow-empty -m init
  echo "$d"
}

expect() { # $1=deny|allow $2=name $3=cwd $4=command
  local out got
  out="$(jq -n --arg c "$4" --arg d "$3" '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}' | "$HOOK")"
  got="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$out" 2>/dev/null)"
  got="${got:-allow}"
  if [[ "$got" == "$1" ]]; then echo "ok   $2"; else echo "FAIL $2 (expected $1, got $got) $out"; fail=1; fi
}

feat="$(new_repo proj/repo-a feat/x)"
dev="$(new_repo proj/repo-b develop)"
mine="$(new_repo other/repo main)"

expect allow "plain push on feature" "$feat" "git push"
expect allow "push -u feature" "$feat" "git push -u origin feat/x"
expect deny  "force push" "$feat" "git push --force"
expect deny  "-f push" "$feat" "git push -f origin feat/x"
expect deny  "+refspec push" "$feat" "git push origin +feat/x"
expect allow "force-with-lease on feature" "$feat" "git push --force-with-lease"
expect deny  "force-with-lease to develop" "$feat" "git push --force-with-lease origin HEAD:develop"
expect deny  "project: push explicit develop" "$feat" "git push origin develop"
expect deny  "project: push HEAD:master" "$feat" "git push origin HEAD:master"
expect deny  "project: plain push while on develop" "$dev" "git push"
expect deny  "git -C into project develop" "/tmp" "git -C $dev push"
expect allow "repo outside PROJECT_ROOT push main" "$mine" "git push origin main"
expect deny  "repo outside PROJECT_ROOT force push" "$mine" "git push --force origin main"
expect allow "not a push" "$feat" "git status && echo push"
expect allow "branch named force-fix" "$feat" "git push origin feat/force-fix"

# default list is "main master": develop is not protected, main is
expect_default() { PROTECTED_BRANCHES="main master" expect "$@"; }
expect_default allow "default list: push develop" "$feat" "git push origin develop"
expect_default deny  "default list: push main" "$feat" "git push origin main"

exit $fail
