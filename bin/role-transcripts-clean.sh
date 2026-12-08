#!/usr/bin/env bash
# Deletes transcripts of standing herdr role agents (Review, Developer, DevOps, QA, Logs, DB, Cleaner).
#
# Criterion: the same bin/role-agent-prompts.ere as session-record.sh / role-clear.sh /
# registry-backfill.sh: a first user prompt like /agent-qa or [QA REQUEST]. Ordinary work
# sessions are not touched. The sessions/*.json registry is not touched either (roles are
# not written there anyway).
#
# Default is a dry run (list only). --apply deletes locally.
# --remote also removes the copies on the history server (otherwise history-sync brings
# fresh files back within 30 days; Cursor transcripts are not synced to the server).
#
#   role-transcripts-clean.sh              # what was found
#   role-transcripts-clean.sh --older-than-days 14
#   role-transcripts-clean.sh --older-than-days 14 --apply --remote
#   ROLE_CLEAN_MIN_AGE_HOURS=0 role-transcripts-clean.sh --apply
set -uo pipefail

ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
. "$ROOT/bin/lib/project-env.sh" || exit 1
ROLE_RE_FILE="${ROLE_RE_FILE:-$ROOT/bin/role-agent-prompts.ere}"
CLAUDE_PROJECTS="${CLAUDE_PROJECTS:-$HOME/.claude/projects}"
CURSOR_PROJECTS="${CURSOR_PROJECTS:-$HOME/.cursor/projects}"
MIN_AGE_HOURS="${ROLE_CLEAN_MIN_AGE_HOURS:-1}"
SSH_TIMEOUT="${SSH_TIMEOUT:-10}"

APPLY=0
REMOTE=0
usage() {
  sed -n '2,17p' "$0" | tr -d '#'
  exit "${1:-0}"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --remote) REMOTE=1 ;;
    --older-than-days)
      [ -n "${2:-}" ] || { printf '--older-than-days needs N\n' >&2; exit 1; }
      case "$2" in ''|*[!0-9]*) printf '--older-than-days: whole number of days\n' >&2; exit 1 ;; esac
      MIN_AGE_HOURS=$(( $2 * 24 ))
      shift
      ;;
    --older-than-days=*)
      d="${1#*=}"
      case "$d" in ''|*[!0-9]*) printf '--older-than-days: whole number of days\n' >&2; exit 1 ;; esac
      MIN_AGE_HOURS=$(( d * 24 ))
      ;;
    -h|--help|help) usage 0 ;;
    *) printf 'unknown flag: %s\n' "$1" >&2; usage 1 ;;
  esac
  shift
done

command -v python3 >/dev/null 2>&1 || { printf 'python3 is required\n' >&2; exit 1; }
[ -f "$ROLE_RE_FILE" ] || { printf 'missing %s\n' "$ROLE_RE_FILE" >&2; exit 1; }

remote_host=''; remote_path="$HISTORY_REMOTE"
if [[ "$HISTORY_REMOTE" == *:* ]]; then
  remote_host="${HISTORY_REMOTE%%:*}"
  remote_path="${HISTORY_REMOTE#*:}"
fi

hits_file=$(mktemp)
err_file=$(mktemp)
remote_rels_file=$(mktemp)
trap 'rm -f "$hits_file" "$err_file" "$remote_rels_file"' EXIT

queue_remote() {
  local path=$1 rel
  case "$path" in
    "$CLAUDE_PROJECTS"/*) rel="${path#"$CLAUDE_PROJECTS"/}" ;;
    *) return 0 ;;
  esac
  printf '%s\n' "$rel" >> "$remote_rels_file"
}

# After the while-read loop: one ssh call, stdin = list of relative paths.
# An ssh inside the loop without -n used to eat the rest of hits_file, so only 1 file was deleted.
flush_remote() {
  [ "$REMOTE" -eq 1 ] || return 0
  [ -n "$remote_path" ] || { printf 'HISTORY_REMOTE is not set (SYNC_SERVER), remote cleanup skipped\n' >&2; return 0; }
  [ -s "$remote_rels_file" ] || return 0
  if [ -n "$remote_host" ]; then
    ssh -o BatchMode=yes -o ConnectTimeout="$SSH_TIMEOUT" "$remote_host" \
      "cd -- $(printf '%q' "$remote_path") && xargs -d '\n' -r rm -f --" \
      < "$remote_rels_file" 2>/dev/null || true
  else
    ( cd -- "$remote_path" && xargs -d '\n' -r rm -f -- ) < "$remote_rels_file" 2>/dev/null || true
  fi
}

# One pass: first user prompt x role-agent-prompts.ere.
# stdout -> path<TAB>hit; stderr -> skipped_young=N
CLAUDE_PROJECTS="$CLAUDE_PROJECTS" \
CURSOR_PROJECTS="$CURSOR_PROJECTS" \
ROLE_RE_FILE="$ROLE_RE_FILE" \
MIN_AGE_HOURS="$MIN_AGE_HOURS" \
python3 - <<'PY' >"$hits_file" 2>"$err_file"
import json, os, re, sys, time
from pathlib import Path

ere = Path(os.environ["ROLE_RE_FILE"]).read_text().strip()
cre = re.compile(ere)
min_age_h = int(os.environ.get("MIN_AGE_HOURS") or "0")
now = time.time()
tag_re = re.compile(r"^\s*<(pasted_content|command-name)[^>]*>\s*", re.I)
skipped_young = 0

def first_lines_claude(path, limit=80):
    with open(path, errors="ignore") as f:
        for i, line in enumerate(f):
            if i >= limit:
                break
            try:
                o = json.loads(line)
            except Exception:
                continue
            if o.get("type") != "user" or o.get("isSidechain") or o.get("isMeta"):
                continue
            c = (o.get("message") or {}).get("content")
            if isinstance(c, list):
                c = "\n".join(
                    x.get("text", "") for x in c
                    if isinstance(x, dict) and x.get("type") == "text"
                )
            if not isinstance(c, str) or not c.strip():
                continue
            c = tag_re.sub("", c)
            yield c.split("\n", 1)[0]

def first_lines_cursor(path, limit=80):
    with open(path, errors="ignore") as f:
        for i, line in enumerate(f):
            if i >= limit:
                break
            try:
                o = json.loads(line)
            except Exception:
                continue
            if o.get("role") != "user":
                continue
            c = (o.get("message") or {}).get("content")
            if isinstance(c, list):
                c = "\n".join(
                    x.get("text", "") for x in c
                    if isinstance(x, dict) and x.get("type") == "text"
                )
            if not isinstance(c, str) or not c.strip():
                continue
            c = tag_re.sub("", c)
            yield c.split("\n", 1)[0]

def is_role(path, kind):
    gen = first_lines_cursor if kind == "cursor" else first_lines_claude
    for line in gen(path):
        if cre.search(line):
            return line.strip().replace("\t", " ")[:100]
    return None

def old_enough(path):
    global skipped_young
    if min_age_h <= 0:
        return True
    try:
        age_h = (now - path.stat().st_mtime) / 3600
    except OSError:
        return False
    if age_h >= min_age_h:
        return True
    skipped_young += 1
    return False

claude_root = Path(os.environ.get("CLAUDE_PROJECTS") or "")
cursor_root = Path(os.environ.get("CURSOR_PROJECTS") or "")

if claude_root.is_dir():
    for path in claude_root.rglob("*.jsonl"):
        if path.name.startswith("agent-"):
            continue
        hit = is_role(path, "claude")
        if not hit:
            continue
        if not old_enough(path):
            continue
        print(f"{path}\t{hit}")

if cursor_root.is_dir():
    for path in cursor_root.glob("*/agent-transcripts/*/*.jsonl"):
        hit = is_role(path, "cursor")
        if not hit:
            continue
        if not old_enough(path):
            continue
        print(f"{path}\t{hit}")

print(f"skipped_young={skipped_young}", file=sys.stderr)
PY

skipped_young=$(sed -n 's/^skipped_young=//p' "$err_file" | tail -1)
skipped_young=${skipped_young:-0}

found=0
bytes=0
deleted=0

while IFS=$'\t' read -r path hit || [ -n "${path:-}" ]; do
  [ -n "${path:-}" ] && [ -f "$path" ] || continue
  found=$((found + 1))
  sz=$(stat -c %s "$path" 2>/dev/null || echo 0)
  bytes=$((bytes + sz))
  printf '%s\t%s\n' "$path" "$hit"
  if [ "$APPLY" -eq 1 ]; then
    rm -f -- "$path" && deleted=$((deleted + 1))
    case "$path" in
      */agent-transcripts/*/*)
        rmdir "$(dirname -- "$path")" 2>/dev/null || true
        ;;
    esac
    queue_remote "$path"
  fi
done < "$hits_file"

flush_remote

printf '\nrole transcripts: %s (%s bytes)' "$found" "$bytes" >&2
[ "$skipped_young" -gt 0 ] && printf ', skipped young (< %s h): %s' "$MIN_AGE_HOURS" "$skipped_young" >&2
if [ "$APPLY" -eq 1 ]; then
  printf ', deleted: %s' "$deleted" >&2
  [ "$REMOTE" -eq 1 ] && printf ' (local+remote)' >&2
else
  printf ' - dry run, to delete: --apply [--remote]' >&2
fi
printf '\n' >&2
exit 0
