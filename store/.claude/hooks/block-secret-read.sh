#!/usr/bin/env bash
# PreToolUse(Read|Grep|Bash): deny reading secret files into context:
#   .env, .env.<x> (not .example/.sample/.template/.dist) and anything under the PROJECT_CREDS_DIR folder.
# Allowed: --defaults-extra-file=..., source .env, grep -q/-c/-l (presence checks), ls.
# Enforces the credentials rule in AGENTS.md. Test: block-secret-read.test.sh
set -u
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done
_here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
for _l in "$_here/../../../bin/lib/project-env.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/project-env.sh"; do
  [ -f "$_l" ] && { . "$_l"; break; }
done
CREDS_BASE="${PROJECT_CREDS_DIR%/}"; CREDS_BASE="${CREDS_BASE##*/}"
in=$(cat)
tool=$(jq -r '.tool_name // empty' <<<"$in")

is_secret() { # $1=path
  local p="${1%/}" b
  b="${p##*/}"
  [ -n "$CREDS_BASE" ] && case "$p" in "$CREDS_BASE"|"$CREDS_BASE"/*|*/"$CREDS_BASE"|*/"$CREDS_BASE"/*) return 0 ;; esac
  case "$b" in
    .env.example|.env.sample|.env.template|.env.dist) return 1 ;;
    .env|.env.*) return 0 ;;
  esac
  return 1
}

deny() {
  jq -n --arg r "block-secret-read: $1 is a secret file. Do not read it into context. Use it via --defaults-extra-file / source, or check a key with grep -q '^NAME=' file." \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}

case "$tool" in
  Read|Grep)
    p=$(jq -r '.tool_input.file_path // .tool_input.path // empty' <<<"$in")
    [ -n "$p" ] && is_secret "$p" && deny "$p"
    exit 0 ;;
  Bash) ;;
  *) exit 0 ;;
esac

cmd=$(jq -r '.tool_input.command // empty' <<<"$in")
[ -z "$cmd" ] && exit 0
cmd=$(sed -E 's/--defaults(-extra)?-file[= ][^[:space:]]+//g' <<<"$cmd")

readers=' cat less more head tail bat batcat grep egrep fgrep rg sed awk strings xxd od hexdump base64 nl tac cut sort uniq diff jq yq cp scp rsync '
while IFS= read -r seg; do
  read -ra w <<<"$(tr -d "\"'" <<<"$seg")"
  i=0
  while [ $i -lt ${#w[@]} ] && { [[ "${w[$i]}" == sudo ]] || [[ "${w[$i]}" == *=* ]]; }; do i=$((i+1)); done
  [ $i -ge ${#w[@]} ] && continue
  verb="${w[$i]##*/}"
  [[ "$readers" == *" $verb "* ]] || continue
  if [[ "$verb" =~ ^(grep|egrep|fgrep|rg)$ ]]; then
    skip=0
    for t in "${w[@]:$((i+1))}"; do
      [[ "$t" =~ ^-[a-zA-Z]*[qcl][a-zA-Z]*$ || "$t" =~ ^--(quiet|silent|count|files-with-matches)$ ]] && skip=1
    done
    [ $skip -eq 1 ] && continue
  fi
  for t in "${w[@]:$((i+1))}"; do
    [[ "$t" == -* ]] && continue
    is_secret "$t" && deny "$t"
  done
done < <(tr ';&|' '\n\n\n' <<<"$cmd")
exit 0
