#!/usr/bin/env bash
# memory-stale.sh [--mark] [memdir]: report memories whose backticked paths/scripts no longer exist.
# --mark writes `stale: "<date>: <refs>"` into metadata and " [stale]" on the MEMORY.md line,
# and removes both once the refs exist again. Memories describe several hosts, so only refs that
# are the same on every host are checked: ~/ paths that resolve into the agent-sync tree, paths
# under $PROJECT_ROOT (absolute or <repo>/<path>, or repo-relative in domain/<repo>/ notes; .env*
# and dot-dirs skipped), bare *.sh names not found anywhere. Run on a host with the project checkouts
# (deferred sweep), not on a timer: hosts would write different dates and conflict in sync.
# Tests: tests/memory-stale.sh
set -u
. "$(dirname "$(readlink -f "$0")")/lib/compat.sh" || exit 1
. "$(dirname "$(readlink -f "$0")")/lib/project-env.sh" || exit 1

MARK=0
[ "${1:-}" = --mark ] && { MARK=1; shift; }
MEM="${1:-$HOME/.claude/projects/$PROJECT_KEY/memory}"
ROOT="${PROJECT_ROOT%/}"
TODAY="$(date +%F)"

SYNC="$(readlink -f "$HOME/.agent-sync" 2>/dev/null)"

script_exists() {
  local d
  command -v "$1" >/dev/null 2>&1 && return 0
  for d in "$HOME/.agent-sync" "$HOME/.claude" "$HOME/.local/bin" "$HOME/bin" "$HOME/.config" "$PROJECT_CREDS_DIR"; do
    [ -d "$d" ] && [ -n "$(find -L "$d" -maxdepth 5 -name "$1" -not -path '*/node_modules/*' -print -quit 2>/dev/null)" ] && return 0
  done
  return 1
}

# synced <path>: its nearest existing ancestor resolves into the agent-sync tree (same on all hosts)
synced() {
  local p="$1"
  [ -n "$SYNC" ] || return 1
  while [ ! -e "$p" ] && [ "$p" != / ]; do p="$(dirname "$p")"; done
  case "$(readlink -f "$p")/" in "$SYNC"/*) return 0 ;; esac
  return 1
}

# repo_has <repo dir> <path>: on disk or in HEAD or origin/$PROJECT_BASE_BRANCH (local checkouts lag)
repo_has() {
  local d="$1" p="${2%/}" ref
  [ -e "$d/$p" ] && return 0
  for ref in HEAD "origin/$PROJECT_BASE_BRANCH"; do
    git -C "$d" rev-parse -q --verify "$ref:$p" >/dev/null 2>&1 && return 0
  done
  return 1
}

# in_root <relpath under $ROOT>: 0 missing, 1 present, 2 not checkable
in_root() {
  local r="$1" first="${1%%/*}"
  case "$first" in ''|.*) return 2 ;; esac
  [ -d "$ROOT/$first/.git" ] || [ -f "$ROOT/$first/.git" ] || return 2
  repo_has "$ROOT/$first" "${r#*/}" && return 1
  [ -e "$MEM/domain/$r" ] && return 1          # link to another domain note
  return 0
}

# ref_missing <ref> <domain repo or empty>: 0 = checked and missing, 1 = present or not checkable
ref_missing() {
  local r="$1" repo="$2"
  r="${r%%:[0-9]*}"                            # file:line
  case "$r" in
    *[\<\>\*\$\{\}:]*|*...*|./*|http*|/) return 1 ;;
  esac
  case "${r##*/}" in .env*) return 1 ;; esac
  case "$r" in
    "~/"*) synced "$HOME/${r#\~/}" || return 1
           [ -e "$HOME/${r#\~/}" ] && return 1; return 0 ;;
    "$ROOT"/*) in_root "${r#"$ROOT"/}"; [ $? -eq 0 ]; return ;;
    /*) return 1 ;;                              # other hosts' paths, URL paths, /clear
  esac
  if [[ "$r" =~ ^[A-Za-z0-9._-]+\.sh$ ]]; then
    script_exists "$r" && return 1; return 0
  fi
  case "$r" in */*) ;; *) return 1 ;; esac
  in_root "$r"; case $? in 0) return 0 ;; 1) return 1 ;; esac
  if [ -n "$repo" ] && [ -d "$ROOT/$repo" ]; then
    case "${r%%/*}" in .*) return 1 ;; esac
    repo_has "$ROOT/$repo" "$r" && return 1; return 0
  fi
  return 1
}

# set_stale <file> <refs or empty>: rewrite the stale line in the frontmatter
set_stale() {
  local f="$1" refs="$2" old new tmp
  old="$(sed -n '2,/^---$/{s/^  stale: "[0-9-]*: \(.*\)"$/\1/p}' "$f")"
  [ "$old" = "$refs" ] && return 0
  new=""; [ -n "$refs" ] && new="  stale: \"$TODAY: $refs\""
  tmp="$(mktemp)"
  awk -v new="$new" '
    NR==1 && /^---$/ { infm=1; print; next }
    infm && /^  stale: / { next }
    infm && /^metadata:$/ { print; if (new != "") print new; done=1; next }
    infm && /^---$/ { if (!done && new != "") { print "metadata:"; print new }; infm=0; print; next }
    { print }' "$f" > "$tmp" && cat "$tmp" > "$f"
  rm -f "$tmp"
}

set_index() { # set_index <relpath> <0|1>
  local idx="$MEM/MEMORY.md" rel="$1" esc
  [ -f "$idx" ] || return 0
  esc="$(printf '%s' "$rel" | sed 's/[.[\*^$/]/\\&/g')"
  if [ "$2" = 1 ]; then
    sed -i "/($esc)/{/ \[stale\]\$/!s/\$/ [stale]/}" "$idx"
  else
    sed -i "/($esc)/s/ \[stale\]\$//" "$idx"
  fi
}

while IFS= read -r -d '' f; do
  rel="${f#"$MEM"/}"
  case "$rel" in MEMORY.md|archive/*) continue ;; esac
  repo=""; case "$rel" in domain/*/*) repo="${rel#domain/}"; repo="${repo%%/*}" ;; esac
  missing=""
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    if ref_missing "$ref" "$repo"; then
      case " $missing " in *" $ref "*) ;; *) missing="${missing:+$missing }$ref" ;; esac
    fi
  done < <(sed '1,/^---$/{1!{/^---$/!d}}' "$f" | grep -o '`[^` ]*`' | tr -d '`"')
  refs="${missing// /, }"
  [ -n "$refs" ] && printf '%s: missing %s\n' "$rel" "$refs"
  if [ "$MARK" = 1 ]; then
    set_stale "$f" "$refs"
    if [ -n "$refs" ]; then set_index "$rel" 1; else set_index "$rel" 0; fi
  fi
done < <(find "$MEM/" -name '*.md' -type f -print0 | sort -z)
exit 0
