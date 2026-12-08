#!/usr/bin/env bash
# herdr-role-label.sh <Role> — where a role agent puts its name.
# Pane is <ws>:p1 (the space's first pane) -> prints "space": the caller renames the workspace
#   as its skill says.
# Any other pane (a role tab inside a task space) -> names the tab "<Role>", stores the role so
#   herdr-pane-meta.sh keeps it in the tab label ("<Role> · <branch>"), prints "tab:<Role>".
# Without HERDR_ENV=1 / HERDR_PANE_ID -> prints "skip". Exit 2 on usage.
set -uo pipefail
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done
role=${1:-}
[ -n "$role" ] || { echo "usage: herdr-role-label.sh <Role>" >&2; exit 2; }
[ "${HERDR_ENV:-}" = 1 ] && [ -n "${HERDR_PANE_ID:-}" ] || { echo skip; exit 0; }

if [ "${HERDR_PANE_ID##*:}" = p1 ]; then
  echo space
  exit 0
fi

dir="${XDG_RUNTIME_DIR:-/tmp}/claude-herdr-meta"
mkdir -p "$dir"
printf '%s\n' "$role" >"$dir/role-${HERDR_PANE_ID//[^A-Za-z0-9]/_}"
[ -n "${HERDR_TAB_ID:-}" ] && herdr tab rename "$HERDR_TAB_ID" "$role" >/dev/null 2>&1
echo "tab:$role"
