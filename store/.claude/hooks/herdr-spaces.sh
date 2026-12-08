#!/usr/bin/env bash
# herdr-spaces.sh — hosts, spaces (label + pane); send by label with one command.
#
#   herdr-spaces                          # all known hosts, spaces table
#   herdr-spaces list [host ...]          # same, optional host filter
#   herdr-spaces me                       # one line: host label pane agent_status (current space)
#   herdr-spaces send <host> <label> [msg]  # msg from the argument or stdin (no argument)
#   herdr-spaces send <host> <label> --file path   # long text / quotes — more reliable
#       local host: herdr-pane-send; remote host: herdr-agent-send.sh (ssh + tailcat)
#       if the text has no From: line, From: <hostname>:$HERDR_PANE_ID is added
#       in zsh/bash do not wrap long text in "..." if it contains the " character — use --file or a heredoc
#
# Columns: host  status  label  pane  agent  context%
# context% comes from pane.tokens.context_pct (written by herdr-pane-meta on Stop).
# Fallback: pane read (N tokens / N.Nk tokens) / window limit (HERDR_CONTEXT_LIMIT_<AGENT>).
set -u
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done

HOOKS=${HERDR_HOOKS:-$HOME/.claude/hooks}
P='[ -d /run/user/$(id -u) ] && export XDG_RUNTIME_DIR=/run/user/$(id -u); PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH; herdr'
me=$(hostname)

HERDR_CONTEXT_LIMIT_CLAUDE="${HERDR_CONTEXT_LIMIT_CLAUDE:-200000}"
HERDR_CONTEXT_LIMIT_CURSOR="${HERDR_CONTEXT_LIMIT_CURSOR:-1000000}"
HERDR_CONTEXT_LIMIT_DEFAULT="${HERDR_CONTEXT_LIMIT_DEFAULT:-$HERDR_CONTEXT_LIMIT_CLAUDE}"

context_limit_for_agent() {
  case "${1:-}" in
    claude|Claude) printf '%s' "$HERDR_CONTEXT_LIMIT_CLAUDE" ;;
    cursor|Cursor) printf '%s' "$HERDR_CONTEXT_LIMIT_CURSOR" ;;
    *)             printf '%s' "$HERDR_CONTEXT_LIMIT_DEFAULT" ;;
  esac
}

# Max token count parsed from pane transcript (footer "76879 tokens", Cursor "18.85k tokens").
tokens_max_from_read_text() {
  local text=$1 line max=0 cur ipart fpart flen
  while IFS= read -r line || [ -n "$line" ]; do
    cur=0
    if [[ "$line" =~ ([0-9]{1,9})[[:space:]]+tokens ]]; then
      cur="${BASH_REMATCH[1]}"
    elif [[ "$line" =~ ([0-9]+)\.([0-9]+)k[[:space:]]+tokens ]]; then
      ipart="${BASH_REMATCH[1]}"
      fpart="${BASH_REMATCH[2]}"
      flen=${#fpart}
      # 10#: otherwise an fpart with a leading zero (19.08k -> 08) is read by bash as octal
      cur=$(( ipart * 1000 + 10#$fpart * 1000 / (10 ** flen) ))
    elif [[ "$line" =~ ([0-9]+)k[[:space:]]+tokens ]]; then
      cur=$(( BASH_REMATCH[1] * 1000 ))
    fi
    [ "$cur" -gt "$max" ] && max=$cur
  done <<<"$text"
  [ "$max" -gt 0 ] && printf '%s' "$max"
}

format_context_pct() {
  local pct=$1
  case "$pct" in ''|*[!0-9]*) printf '-'; return ;; esac
  [ "$pct" -gt 100 ] && pct=100
  printf '%s%%' "$pct"
}

# Fallback when the meta token is not written yet (a pane without a Stop).
# timeout cannot wrap the shell function herdr_json, only the herdr/ssh binary.
context_pct_from_pane_read() {
  local host=$1 pane=$2 agent=$3
  local read_out tokens limit pct
  [ "$pane" = "-" ] || [ "$pane" = "null" ] && { printf '-'; return; }
  if [ "$host" = "$me" ]; then
    [ -d /run/user/$(id -u) ] && export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
    read_out=$(timeout 6 herdr pane read "$pane" --source recent-unwrapped --lines 200 2>/dev/null) || true
  else
    read_out=$(herdr_json "$host" pane read "$pane" --source recent-unwrapped --lines 200 2>/dev/null) || true
  fi
  tokens=$(tokens_max_from_read_text "$read_out")
  [ -z "$tokens" ] && { printf '-'; return; }
  limit=$(context_limit_for_agent "$agent")
  [ -z "$limit" ] || [ "$limit" -eq 0 ] 2>/dev/null && { printf '-'; return; }
  pct=$(( tokens * 100 / limit ))
  format_context_pct "$pct"
}

usage() {
  sed -n '2,11p' "$0" | tr -d '#'
  exit "${1:-0}"
}

known_hosts() {
  {
    printf '%s\n' "$me"
    for d in "$HOME"/.agent-sync/sessions/*/; do
      [ -d "$d" ] || continue
      basename "$d"
    done
  } | sort -u
}

remote_user() {
  local host=$1
  jq -r '.home' "$HOME/.agent-sync/sessions/$host"/*.json 2>/dev/null |
    sort -u | head -1 | xargs -r basename
}

# run HOST REMOTE_CMD — stdout of the command; ssh exit code
remote_run() {
  local host=$1 cmd=$2
  local user out rc addr tc
  user=$(remote_user "$host")
  user=${user:-$USER}
  addr=$(sed -n "s/^$host=//p" "$HOME/.config/herdr-hosts.conf" 2>/dev/null | head -1)
  tc="$HOME/.local/bin/tailcat"
  if [ -n "$addr" ] && [ -x "$tc" ]; then
    out=$(timeout 60 ssh -n -o BatchMode=yes -o ConnectTimeout=10 \
      -o StrictHostKeyChecking=accept-new \
      -o UserKnownHostsFile="$HOME/.config/tailcat/known_hosts" \
      -o ProxyCommand="$tc $addr 22" \
      "$user@$host-tc" "$cmd" 2>&1)
    rc=$?
    if [ $rc -ne 255 ] && [ $rc -ne 124 ]; then
      printf '%s' "$out"
      return $rc
    fi
  fi
  out=$(timeout 30 ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$user@$host" "$cmd" 2>&1)
  rc=$?
  printf '%s' "$out"
  return $rc
}

herdr_json() {
  local host=$1
  shift
  if [ "$host" = "$me" ]; then
    [ "$AGENT_SYNC_OS" = darwin ] || export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
    herdr "$@" 2>&1
  else
    remote_run "$host" "$P $(printf '%q ' "$@")"
  fi
}

print_table_header() {
  printf 'host\tstatus\tlabel\tpane\tagent\tcontext%%\n'
}

print_spaces() {
  local host=$1 ws panes err
  ws=$(herdr_json "$host" workspace list)
  if ! jq -e '.result.workspaces' <<<"$ws" >/dev/null 2>&1; then
    err=$(head -c 120 <<<"$ws" | tr '\n' ' ')
    if grep -q 'login.tailscale.com' <<<"$ws"; then
      printf '%s\tssh-auth\t-\t-\t%s\t-\n' "$host" "$(grep -o 'https://[^ ]*' <<<"$ws" | head -1)"
    else
      printf '%s\tunreachable\t-\t-\t%s\t-\n' "$host" "$err"
    fi
    return 1
  fi
  panes=$(herdr_json "$host" pane list)
  if ! jq -e '.result.panes' <<<"$panes" >/dev/null 2>&1; then
    printf '%s\tno-panes\t-\t-\t-\t-\n' "$host"
    return 1
  fi
  while IFS=$'\t' read -r label status wsid; do
    local row pane agent ctx meta_pct
    # main pane = <ws>:p1 (the space's first pane: PM in a task space), else the first listed
    IFS=$'\t' read -r pane agent meta_pct < <(jq -r --arg w "$wsid" '
      [.result.panes[] | select(.workspace_id == $w)]
      | (map(select(.pane_id == ($w + ":p1")))[0] // .[0]) // {}
      | [.pane_id // "", .agent // "-", .tokens.context_pct // ""] | @tsv' <<<"$panes")
    [ -z "$pane" ] || [ "$pane" = "null" ] && pane="-"
    [ -z "$agent" ] || [ "$agent" = "null" ] && agent="-"
    case "$meta_pct" in
      ''|*[!0-9]*) ctx=$(context_pct_from_pane_read "$host" "$pane" "$agent") ;;
      *)           ctx=$(format_context_pct "$meta_pct") ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$host" "$status" "$label" "$pane" "$agent" "$ctx"
  done < <(jq -r '.result.workspaces[] | [.label, .agent_status, .workspace_id] | @tsv' <<<"$ws")
}

cmd_list() {
  local hosts=() h
  if [ $# -gt 0 ]; then hosts=("$@"); else
    while IFS= read -r h; do hosts+=("$h"); done < <(known_hosts)
  fi
  print_table_header
  for h in "${hosts[@]}"; do
    print_spaces "$h" || true
  done
}

cmd_me() {
  if [ -z "${HERDR_ENV:-}" ]; then
    printf 'not in herdr\n'
    return 0
  fi
  local wsid="${HERDR_WORKSPACE_ID:-}"
  local pane="${HERDR_PANE_ID:-}"
  if [ -z "$wsid" ]; then
    printf 'not in herdr\n'
    return 0
  fi
  local ws label status
  ws=$(herdr_json "$me" workspace get "$wsid")
  label=$(jq -r '.result.workspace.label // empty' <<<"$ws" 2>/dev/null)
  status=$(jq -r '.result.workspace.agent_status // empty' <<<"$ws" 2>/dev/null)
  if [ -z "$label" ]; then
    # fallback: list and pick by id
    ws=$(herdr_json "$me" workspace list)
    label=$(jq -r --arg w "$wsid" '
      .result.workspaces[]? | select(.workspace_id == $w) | .label' <<<"$ws" 2>/dev/null | head -1)
    status=$(jq -r --arg w "$wsid" '
      .result.workspaces[]? | select(.workspace_id == $w) | .agent_status' <<<"$ws" 2>/dev/null | head -1)
  fi
  [ -z "$pane" ] && pane="-"
  [ -z "$label" ] && label="-"
  [ -z "$status" ] && status="-"
  printf '%s\t%s\t%s\t%s\n' "$me" "$label" "$pane" "$status"
}

resolve_local_pane() {
  local label=$1 ws panes wsid pane st
  ws=$(herdr workspace list)
  wsid=$(jq -r --arg l "$label" '
    [.result.workspaces[]
      | select(.label == $l or (.label | startswith($l + "-")))
      | . + {rank: (
          if .agent_status == "idle" then 0
          elif .agent_status == "done" then 1
          elif .agent_status == "blocked" then 2
          else 3 end)}]
    | sort_by(.rank, .number)
    | .[0].workspace_id // empty' <<<"$ws")
  if [ -z "$wsid" ] || [ "$wsid" = "null" ]; then
    printf 'no-pane\tno space %s. Available: %s\n' "$label" \
      "$(jq -r '.result.workspaces[].label' <<<"$ws" | tr '\n' ' ')" >&2
    return 5
  fi
  st=$(jq -r --arg w "$wsid" '.result.workspaces[] | select(.workspace_id == $w) | .agent_status' <<<"$ws")
  if [ "$st" = "working" ]; then
    printf 'busy\t%s working\n' "$label" >&2
    return 6
  fi
  panes=$(herdr pane list --workspace "$wsid")
  pane=$(jq -r --arg w "$wsid" '(.result.panes | map(select(.pane_id == ($w + ":p1")))[0] // .[0]).pane_id' <<<"$panes")
  [ -z "$pane" ] || [ "$pane" = "null" ] && { printf 'no-pane\tno pane in %s\n' "$wsid" >&2; return 5; }
  printf '%s' "$pane"
}

prepend_from() {
  local msg=$1
  if grep -q '^From:' <<<"$msg" || grep -q $'\nFrom:' <<<"$msg"; then
    printf '%s' "$msg"
    return
  fi
  local from="${HERDR_FROM:-}"
  if [ -z "$from" ] && [ -n "${HERDR_PANE_ID:-}" ]; then
    from="$me:$HERDR_PANE_ID"
  fi
  if [ -n "$from" ]; then
    printf 'From: %s\n\n%s' "$from" "$msg"
  else
    printf '%s' "$msg"
  fi
}

cmd_send() {
  local host=$1 label=$2
  shift 2
  local msg=
  if [ "${1:-}" = "--file" ] || [ "${1:-}" = "-f" ]; then
    [ -n "${2:-}" ] || { printf 'send-fail\t--file needs a path\n' >&2; exit 1; }
    msg=$(cat "$2") || exit 1
  else
    msg=${1-}
    [ $# -eq 0 ] && msg=$(cat)
  fi
  [ -z "$msg" ] && { printf 'send-fail\tempty message\n' >&2; exit 1; }
  msg=$(prepend_from "$msg")

  if [ "$host" = "$me" ]; then
    local pane
    pane=$(resolve_local_pane "$label") || exit $?
    "$HOOKS/herdr-pane-send.sh" "$pane" "$msg"
    exit $?
  fi
  exec "$HOOKS/herdr-agent-send.sh" "$host" --label "$label" "$msg"
}

case "${1:-list}" in
  -h|--help|help) usage 0 ;;
  list|board) shift; cmd_list "$@" ;;
  me) cmd_me ;;
  send)
    shift
    [ $# -ge 2 ] || usage 1
    cmd_send "$@"
    ;;
  hosts)
    known_hosts
    ;;
  *)
    cmd_list "$@"
    ;;
esac
