#!/usr/bin/env bash
# PreToolUse(Bash): destructive SQL / Mongo commands sent through a DB client.
#   DROP, TRUNCATE, ALTER TABLE, DELETE or UPDATE without WHERE, mongo drop/deleteMany({})
#   -> ask on dev/local, deny when the command targets replica/staging/prod.
# Test: sql-guard.test.sh
set -u
in=$(cat)
cmd=$(jq -r '.tool_input.command // empty' <<<"$in")
[ -z "$cmd" ] && exit 0

grep -qiE '(^|[;&|([:space:]])(mysql|mariadb|psql|sqlite3|mongosh|mongo|clickhouse(-client)?)([[:space:]]|$)' <<<"$cmd" || exit 0

low=$(tr '[:upper:]' '[:lower:]' <<<"$cmd")
hit=""
grep -qE 'drop[[:space:]]+(table|database|schema|index|view)\b' <<<"$low" && hit="DROP"
grep -qE '(^|[^a-z_])truncate[[:space:]]' <<<"$low" && hit="TRUNCATE"
grep -qE 'alter[[:space:]]+table\b' <<<"$low" && hit="ALTER TABLE"
while IFS= read -r s; do
  [ -n "$s" ] && ! grep -qE '\bwhere\b' <<<"$s" && hit="DELETE without WHERE"
done < <(grep -oE "(^|[^a-z_])delete[[:space:]]+from[^;'\"]*" <<<"$low")
while IFS= read -r s; do
  [ -n "$s" ] && ! grep -qE '\bwhere\b' <<<"$s" && hit="UPDATE without WHERE"
done < <(grep -oE "(^|[^a-z_])update[[:space:]]+[a-z0-9_.\`]+[[:space:]]+set[^;'\"]*" <<<"$low")
grep -qE '\.drop(database)?\(|\.(deletemany|remove|updatemany)\([[:space:]]*\{[[:space:]]*\}' <<<"$low" && hit="Mongo drop / empty-filter write"
[ -z "$hit" ] && exit 0

if grep -qE 'replica|staging|prod' <<<"$low"; then
  decision=deny
  reason="sql-guard: $hit against replica/staging/prod is blocked. Run it on dev or local, or ask the user to run it themselves."
else
  decision=ask
  reason="sql-guard: $hit. Destructive DB command, confirm with the user."
fi
jq -n --arg d "$decision" --arg r "$reason" \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'
