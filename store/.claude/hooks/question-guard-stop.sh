#!/usr/bin/env bash
# Stop hook: a reply that ends with a plain question (no [awaiting-user] block) is sent back once
# to be rewritten with the AGENTS.md "Questions to the user" block. Test: question-guard-stop.test.sh
set -uo pipefail
payload=$(cat)

[ "$(jq -r '.stop_hook_active // false' <<<"$payload" 2>/dev/null)" = true ] && exit 0
text=$(jq -r '.last_assistant_message // ""' <<<"$payload" 2>/dev/null)
[ -n "$text" ] || exit 0
case "$text" in *'[awaiting-user]'*) exit 0 ;; esac

line=$(printf '%s\n' "$text" | sed '/^[[:space:]]*$/d' | tail -1 | tr -d '\r' | sed 's/[[:space:]_*`~]*$//')
[[ "$line" == *'?' ]] || exit 0

jq -n '{decision:"block", reason:"Your reply ends with a plain question. Rewrite only its ending: move the question into the final block from AGENTS.md \"Questions to the user\" (---, [awaiting-user], **❓ Question**, one short paragraph in the user language, ---). Do not repeat the rest of the reply. If it was not a question to the user, end with a statement instead."}'
