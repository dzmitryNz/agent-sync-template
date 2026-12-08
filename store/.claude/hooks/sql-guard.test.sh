#!/usr/bin/env bash
# Tests for sql-guard.sh. Run: ~/.claude/hooks/sql-guard.test.sh
set -uo pipefail
HOOK="$(dirname "$(readlink -f "$0")")/sql-guard.sh"
fail=0

expect() { # $1=deny|ask|allow $2=name $3=command
  local out got
  out="$(jq -n --arg c "$3" '{tool_name:"Bash",cwd:"/tmp",tool_input:{command:$c}}' | "$HOOK")"
  got="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$out" 2>/dev/null)"
  got="${got:-allow}"
  if [[ "$got" == "$1" ]]; then echo "ok   $2"; else echo "FAIL $2 (expected $1, got $got) $out"; fail=1; fi
}

DEV='mysql --defaults-extra-file=../acme-creds/dev.cnf acme'
REP='mysql --defaults-extra-file=../acme-creds/replica.cnf acme'
STG='mysql --defaults-extra-file=../acme-creds/staging.cnf acme'

expect allow "select" "$DEV -e 'SELECT * FROM packages WHERE id=1'"
expect allow "non-db command mentioning drop table" "git commit -m 'drop table users'"
expect allow "delete with where" "$DEV -e \"DELETE FROM t WHERE id=5\""
expect allow "update with where" "$DEV -e \"UPDATE t SET a=1 WHERE id=5\""
expect ask  "drop table on dev" "$DEV -e 'DROP TABLE t'"
expect ask  "truncate on dev" "$DEV -e 'truncate table t'"
expect ask  "alter table on dev" "$DEV -e 'ALTER TABLE t ADD c int'"
expect ask  "delete without where" "$DEV -e 'DELETE FROM t'"
expect ask  "update without where" "$DEV -e 'update t set a=1'"
expect ask  "psql drop database" "psql -p 5800 -c 'DROP DATABASE x'"
expect ask  "heredoc into mysql" "$DEV <<'SQL'
DELETE FROM t;
SQL"
expect deny "drop on replica" "$REP -e 'DROP TABLE t'"
expect deny "delete on staging" "$STG -e 'DELETE FROM t'"
expect deny "psql on prod host" "psql -h db.prod.example -c 'TRUNCATE t'"
expect ask  "mongosh drop" "mongosh acme --eval 'db.orders.drop()'"
expect ask  "mongosh deleteMany empty filter" "mongosh acme --eval 'db.orders.deleteMany({})'"
expect allow "mongosh find" "mongosh acme --eval 'db.orders.find({})'"

exit $fail
