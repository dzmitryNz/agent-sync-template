#!/usr/bin/env bash
# Tests for herdr-task-role.sh with a fake herdr. Run: ./herdr-task-role.test.sh
set -uo pipefail
SCRIPT="$(dirname "$(readlink -f "$0")")/herdr-task-role.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0
check() { if [ "$2" -eq 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

# fake herdr: panes from $tmp/panes.json, tab labels from $tmp/tabs.json, calls logged to $tmp/calls
cat >"$tmp/herdr" <<EOF
#!/usr/bin/env bash
echo "\$*" >>"$tmp/calls"
case "\$1 \$2" in
  "pane list") cat "$tmp/panes.json" ;;
  "tab list")  cat "$tmp/tabs.json" ;;
  "tab create") n=\$(( \$(jq '.result.panes|length' "$tmp/panes.json") + 1 ))
     jq --arg p "wT:p\$n" --arg t "wT:t\$n" '.result.panes += [{pane_id:\$p,tab_id:\$t,agent_status:"idle"}]' \
       "$tmp/panes.json" >"$tmp/p.new" && mv "$tmp/p.new" "$tmp/panes.json"
     printf '{"result":{"root_pane":{"pane_id":"wT:p%s"},"tab":{"tab_id":"wT:t%s"}}}\n' "\$n" "\$n" ;;
  *) echo '{"result":{}}' ;;
esac
EOF
chmod +x "$tmp/herdr"
run() { HOME="$tmp/home" HERDR_BIN="$tmp/herdr" HERDR_WORKSPACE_ID=wT XDG_RUNTIME_DIR="$tmp/rt" "$SCRIPT" "$@"; }
panes() { jq -n --argjson p "$1" '{result:{panes:$p}}' >"$tmp/panes.json"; }
tabs()  { jq -n --argjson t "$1" '{result:{tabs:$t}}' >"$tmp/tabs.json"; }
mkdir -p "$tmp/rt/claude-herdr-meta"

# 1. no QA tab -> creates one, starts claude on haiku, records the role
panes '[{"pane_id":"wT:p1","tab_id":"wT:t1","agent_status":"idle"}]'; tabs '[{"tab_id":"wT:t1","label":"acme"}]'
: >"$tmp/calls"; out=$(run QA); rc=$?
check "create exit 0" $rc
check "create prints new pane" "$( [ "$out" = "$(printf 'wT:p2\tnew')" ]; echo $?)"
check "create tab labelled" "$(grep -q 'tab create --workspace wT .*--label QA' "$tmp/calls"; echo $?)"
check "start qa on haiku" "$(grep -q 'agent start .*--kind claude --pane wT:p2 -- --model haiku' "$tmp/calls"; echo $?)"
check "role recorded" "$( [ "$(cat "$tmp/rt/claude-herdr-meta/role-wT_p2" 2>/dev/null)" = QA ]; echo $?)"

# 2. QA tab exists -> reuse, nothing created
: >"$tmp/calls"; out=$(run QA)
check "reuse prints existing" "$( [ "$out" = "$(printf 'wT:p2\tidle')" ]; echo $?)"
check "reuse creates nothing" "$(! grep -q 'tab create' "$tmp/calls"; echo $?)"

# 3. existing role found by tab label too (no role file)
panes '[{"pane_id":"wT:p1","tab_id":"wT:t1","agent_status":"idle"},{"pane_id":"wT:p5","tab_id":"wT:t5","agent_status":"working"}]'
tabs '[{"tab_id":"wT:t1","label":"acme"},{"tab_id":"wT:t5","label":"Developer · fix/x"}]'
out=$(run Developer)
check "found by label" "$( [ "$out" = "$(printf 'wT:p5\tworking')" ]; echo $?)"

# 4. --new adds a second, a third is refused (exit 3); Developer starts on sonnet
: >"$tmp/calls"; out=$(run Developer --new)
check "second dev created" "$(grep -q 'agent start .*-- --model sonnet' "$tmp/calls"; echo $?)"
run Developer --new >/dev/null 2>&1; check "third refused" $(( $? != 3 ))

# 5. p1 is never a role; unknown role is a usage error
rm -f "$tmp/rt/claude-herdr-meta/"role-*
panes '[{"pane_id":"wT:p1","tab_id":"wT:t1","agent_status":"idle"}]'; tabs '[{"tab_id":"wT:t1","label":"QA"}]'
: >"$tmp/calls"; out=$(run QA)
check "p1 not taken as role" "$(grep -q 'tab create' "$tmp/calls"; echo $?)"
run Docs >/dev/null 2>&1; check "bad role exit 2" $(( $? != 2 ))

# 6. role files: present -> passed to claude; missing -> flags left out
mkdir -p "$tmp/home/.claude/roles"
: >"$tmp/home/.claude/roles/role.settings.json"; : >"$tmp/home/.claude/roles/none.mcp.json"
panes '[{"pane_id":"wT:p1","tab_id":"wT:t1","agent_status":"idle"}]'; tabs '[{"tab_id":"wT:t1","label":"acme"}]'
: >"$tmp/calls"; run QA >/dev/null
check "present files passed" "$(grep -q -- "--settings $tmp/home/.claude/roles/role.settings.json --strict-mcp-config --mcp-config $tmp/home/.claude/roles/none.mcp.json" "$tmp/calls"; echo $?)"
rm -f "$tmp/home/.claude/roles/"*.json "$tmp/rt/claude-herdr-meta/"role-*
panes '[{"pane_id":"wT:p1","tab_id":"wT:t1","agent_status":"idle"}]'
: >"$tmp/calls"; run QA >/dev/null; rc=$?
check "missing files: still starts" $rc
check "missing files: flags left out" "$(grep 'agent start' "$tmp/calls" | grep -q -e '--settings' -e '--mcp-config'; echo $(( $? == 0 )))"
check "missing files: model kept" "$(grep -q 'agent start .*-- --model haiku --effort low *$' "$tmp/calls"; echo $?)"

exit $fail
