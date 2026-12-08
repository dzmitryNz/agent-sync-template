#!/usr/bin/env bash
# herdr-task-role.sh <Developer|QA> [--new] — PM's role tab in its own (task) space.
# Prints "<pane>\t<agent_status>" for each existing tab of the role (pane not <ws>:p1; role found by
# herdr-role-label's record or a tab label starting with the role). None (or --new) -> creates a
# tab labelled <Role>, starts claude with the role's model/settings (as in the agent-* skills),
# records the role and prints "<pane>\tnew". At most 2 tabs per role: a third --new exits 3.
# Then send the request: herdr-handoff.sh --no-clear <pane> agent-<role> "...".
set -uo pipefail
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done
herdr=${HERDR_BIN:-herdr}
role=${1:-}; new=0; [ "${2:-}" = --new ] && new=1
roles="$HOME/.claude/roles"
# a flag whose file is missing is left out (generic files ship in store/.claude/roles/)
case "$role" in
  Developer) args=(--model sonnet); settings=role.settings.json; mcp=codegraph.mcp.json ;;
  QA)        args=(--model haiku --effort low); settings=role.settings.json; mcp=none.mcp.json ;;
  *) echo "usage: herdr-task-role.sh <Developer|QA> [--new]" >&2; exit 2 ;;
esac
[ -f "$roles/$settings" ] && args+=(--settings "$roles/$settings")
[ -f "$roles/$mcp" ] && args+=(--strict-mcp-config --mcp-config "$roles/$mcp")
ws=${HERDR_WORKSPACE_ID:?not in a herdr pane}
dir="${XDG_RUNTIME_DIR:-/tmp}/claude-herdr-meta"; mkdir -p "$dir"
role_of() { local f="$dir/role-${1//[^A-Za-z0-9]/_}"; [ -s "$f" ] && head -1 "$f"; }

panes=$("$herdr" pane list --workspace "$ws")
tabs=$("$herdr" tab list --workspace "$ws")
found=()
while IFS=$'\t' read -r pane tab status; do
  [ "$pane" = "$ws:p1" ] && continue
  label=$(jq -r --arg t "$tab" '.result.tabs[]? | select(.tab_id == $t) | .label // ""' <<<"$tabs")
  r=$(role_of "$pane")
  if [ "$r" = "$role" ] || { [ -z "$r" ] && [[ "$label" == "$role" || "$label" == "$role "* ]]; }; then
    found+=("$pane"$'\t'"$status")
  fi
done < <(jq -r '.result.panes[] | [.pane_id, .tab_id, (.agent_status // "unknown")] | @tsv' <<<"$panes")

if [ ${#found[@]} -gt 0 ] && [ $new -eq 0 ]; then printf '%s\n' "${found[@]}"; exit 0; fi
[ ${#found[@]} -ge 2 ] && { echo "limit: ${#found[@]} $role tabs in $ws already (max 2)" >&2; printf '%s\n' "${found[@]}"; exit 3; }

out=$("$herdr" tab create --workspace "$ws" --cwd "${PWD}" --label "$role" --no-focus) || exit 1
pane=$(jq -r '.result.root_pane.pane_id // empty' <<<"$out")
[ -n "$pane" ] || { echo "tab create gave no pane: $out" >&2; exit 1; }
n=$(( ${#found[@]} + 1 ))
"$herdr" agent start "$(tr 'A-Z' 'a-z' <<<"$role")-${ws//:/}-$n" --kind claude --pane "$pane" -- "${args[@]}" >/dev/null || {
  echo "agent start failed in $pane" >&2; exit 1; }
printf '%s\n' "$role" >"$dir/role-${pane//[^A-Za-z0-9]/_}"
printf '%s\tnew\n' "$pane"
