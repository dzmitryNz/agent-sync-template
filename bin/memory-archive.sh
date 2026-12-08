#!/usr/bin/env bash
# memory-archive.sh [--dir memdir] <old> (<new> | --reason "<why>")
# Archives a replaced or wrong memory instead of deleting it: moves <old>.md to archive/,
# records archived/superseded_by/reason, adds supersedes to <new>, drops the MEMORY.md line,
# prints memories that still link [[old]]. Archived files are not in the index, so not recalled.
# Tests: tests/memory-archive.sh
set -u
. "$(dirname "$(readlink -f "$0")")/lib/compat.sh" || exit 1
. "$(dirname "$(readlink -f "$0")")/lib/project-env.sh" || exit 1

MEM="$HOME/.claude/projects/$PROJECT_KEY/memory"
old="" new="" reason=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) MEM="$2"; shift 2 ;;
    --reason) reason="$2"; shift 2 ;;
    *) if [ -z "$old" ]; then old="${1%.md}"; else new="${1%.md}"; fi; shift ;;
  esac
done

die() { printf 'memory-archive: %s\n' "$1" >&2; exit 1; }
[ -n "$old" ] || die "usage: memory-archive.sh [--dir memdir] <old> (<new> | --reason \"<why>\")"
[ -n "$new" ] || [ -n "$reason" ] || die "give the replacing memory or --reason"
[ -f "$MEM/$old.md" ] || die "no memory $MEM/$old.md"
[ -z "$new" ] || [ -f "$MEM/$new.md" ] || die "no memory $MEM/$new.md"
[ ! -e "$MEM/archive/$old.md" ] || die "archive/$old.md already exists"

# add_meta <file> <line...>: append lines to the frontmatter metadata block (create it if absent)
add_meta() {
  local f="$1" tmp; shift
  tmp="$(mktemp)"
  ADD="$(printf '%s\n' "$@")" awk '
    NR==1 && /^---$/ { infm=1; print; next }
    infm && /^metadata:$/ { inmeta=1; print; next }
    infm && inmeta && !/^  / { print ENVIRON["ADD"]; inmeta=0; done=1 }
    infm && /^---$/ { if (!done) { print "metadata:"; print ENVIRON["ADD"] }; infm=0; print; next }
    { print }' "$f" > "$tmp" && cat "$tmp" > "$f"
  rm -f "$tmp"
}

mkdir -p "$MEM/archive"
lines=("  archived: $(date +%F)")
[ -n "$new" ] && lines+=("  superseded_by: $new")
[ -n "$reason" ] && lines+=("  reason: \"${reason//\"/\'}\"")
add_meta "$MEM/$old.md" "${lines[@]}"
mv "$MEM/$old.md" "$MEM/archive/$old.md"
[ -n "$new" ] && add_meta "$MEM/$new.md" "  supersedes: $old"
[ -f "$MEM/MEMORY.md" ] && sed -i "/($(printf '%s' "$old" | sed 's/[.[\*^$/]/\\&/g')\.md)/d" "$MEM/MEMORY.md"

links="$(grep -rlF --include='*.md' --exclude-dir=archive "[[$old]]" "$MEM" 2>/dev/null | sed "s|^$MEM/||")"
printf 'archived %s -> archive/%s.md\n' "$old" "$old"
[ -z "$links" ] || printf 'still linking [[%s]]: %s\n' "$old" "$(printf '%s' "$links" | paste -sd ' ' -)"
exit 0
