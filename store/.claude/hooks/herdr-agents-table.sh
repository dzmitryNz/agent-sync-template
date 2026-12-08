#!/usr/bin/env bash
# herdr-agents-table.sh — table of local herdr spaces like the sidebar: space, agent, state, detail.
# detail = the sidebar line for the current state (state_labels), cut to 40 chars.
set -u
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done
{
  printf '#\tSPACE\tAGENT\tSTATE\tDETAIL\n'
  panes=$(herdr pane list 2>/dev/null)
  herdr workspace list 2>/dev/null | jq -r --argjson p "${panes:-null}" '
    ($p.result.panes // []) as $ps
    | .result.workspaces[]
    | . as $w
    | ($ps | map(select(.workspace_id == $w.workspace_id)) | first // {}) as $pane
    | [ $w.number, $w.label, ($pane.agent // "-"), $w.agent_status,
        (($pane.state_labels // {})[$w.agent_status] // "-" | .[0:40]) ]
    | map(tostring) | join("\t")'
} | column -t -s$'\t'

echo
[ -x "$HOME/.claude/hooks/herdr-limits-footer.sh" ] && "$HOME/.claude/hooks/herdr-limits-footer.sh"
