#!/usr/bin/env bash
# Tests for block-secret-read.sh. Run: ~/.claude/hooks/block-secret-read.test.sh
set -uo pipefail
HOOK="$(dirname "$(readlink -f "$0")")/block-secret-read.sh"
export PROJECT_ROOT=/home/me/acme PROJECT_CREDS_DIR=/home/me/acme-creds
fail=0

check() { # $1=expected $2=name $3=json input
  local out got
  out="$("$HOOK" <<<"$3")"
  got="$(jq -r '.hookSpecificOutput.permissionDecision // empty' <<<"$out" 2>/dev/null)"
  got="${got:-allow}"
  if [[ "$got" == "$1" ]]; then echo "ok   $2"; else echo "FAIL $2 (expected $1, got $got) $out"; fail=1; fi
}
bash_() { check "$1" "$2" "$(jq -n --arg c "$3" '{tool_name:"Bash",cwd:"/tmp",tool_input:{command:$c}}')"; }
read_() { check "$1" "$2" "$(jq -n --arg p "$3" '{tool_name:"Read",cwd:"/tmp",tool_input:{file_path:$p}}')"; }

read_ deny  "Read .env" "/home/me/x/.env"
read_ deny  "Read .env.local" "/home/me/x/.env.local"
read_ deny  "Read creds file" "/home/me/acme-creds/dev.cnf"
read_ allow "Read .env.example" "/home/me/x/.env.example"
read_ allow "Read .envrc-like name" "/home/me/x/src/environment.ts"
read_ allow "Read normal file" "/home/me/x/README.md"

bash_ deny  "cat .env" "cat .env"
bash_ deny  "head .env.production" "cd app && head -5 .env.production"
bash_ deny  "grep values in .env" "grep DB_ .env"
bash_ deny  "cat creds" "cat ../acme-creds/pg.cnf"
bash_ deny  "rg over creds dir" "rg password ../acme-creds/"
bash_ allow "grep -q presence check" "grep -q '^DB_HOST=' .env && echo yes"
bash_ allow "grep -c count" "grep -c DB_ .env"
bash_ allow "defaults-extra-file" "mysql --defaults-extra-file=../acme-creds/dev.cnf -e 'select 1'"
bash_ allow "cat .env.example" "cat .env.example"
bash_ allow "source .env" "set -a; source .env; set +a; npm start"
bash_ allow "ls dir" "ls -la ../acme-creds/"
bash_ allow "unrelated" "git status"

exit $fail
