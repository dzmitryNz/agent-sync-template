#!/usr/bin/env bash
# qa-compare.sh <head-wt> <base-wt> [--suites unit[,integration]] [--paths a,b] [--red] [--to <pane>]
# Default: run tests on head; re-run only the failed files on base; split failures into
#   regression (red only on head) and pre-existing (red on base too). FAIL only on regressions.
# --red: copy test files changed on head (vs merge-base with base) into base, run them there and
#   on head. RED OK = every one fails on base and head is green. Base is restored afterwards.
# Base must be a clean worktree (wt-new <repo> <task>-base). Exit: 0 OK, 1 FAIL, 2 usage/dirty base.
set -uo pipefail
for _compat in "$(dirname "$(readlink -f "$0")")/../../../bin/lib/compat.sh" "${SYNC_HOME:-$HOME/.agent-sync}/bin/lib/compat.sh"; do [ -f "$_compat" ] && { . "$_compat" || exit 1; break; }; done

usage() { echo "usage: qa-compare.sh <head-wt> <base-wt> [--suites unit,integration] [--paths a,b] [--red] [--to <pane>]" >&2; exit 2; }
[ $# -ge 2 ] || usage
head=$(cd "$1" 2>/dev/null && pwd) || usage
base=$(cd "$2" 2>/dev/null && pwd) || usage
shift 2
suites=unit paths="" red=0 to=""
while [ $# -gt 0 ]; do
  case "$1" in
    --suites) [ $# -ge 2 ] || usage; suites=$2; shift 2 ;;
    --paths)  [ $# -ge 2 ] || usage; paths=$2; shift 2 ;;
    --red)    red=1; shift ;;
    --to)     [ $# -ge 2 ] || usage; to=$2; shift 2 ;;
    *) usage ;;
  esac
done
for s in ${suites//,/ }; do case "$s" in unit|integration) ;; *) usage ;; esac; done
for d in "$head" "$base"; do
  git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || { echo "qa-compare: $d is not a git worktree" >&2; exit 2; }
done
if [ -n "$(git -C "$base" status --porcelain --untracked-files=no)" ]; then
  echo "qa-compare: base worktree $base has local changes; use a clean one (wt-new <repo> <task>-base)" >&2
  exit 2
fi

here="$(dirname "$(readlink -f "$0")")"
run="$here/qa-run.sh"
send=${QA_RUN_SEND:-$HOME/.claude/hooks/herdr-pane-send.sh}
root=${QA_RUN_LOG_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/qa-run}/compare-$(basename "$head")
hl="$root/head" bl="$root/base"
rm -rf "$root"; mkdir -p "$hl" "$bl"

name_of() { local b; b=$(git -C "$1" branch --show-current); echo "${b:-detached@$(git -C "$1" rev-parse --short HEAD)}"; }
repo=$(basename "$(git -C "$head" remote get-url origin 2>/dev/null || echo "$head")" .git)
title="$repo · $(name_of "$head") vs $(name_of "$base")"
MAX=15

fmt() { sed "s/\t/ › /; s/^/  $1: /" | head -n $MAX; }   # "file<TAB>case" -> "  label: file › case"
suite_line() { grep -m1 "^$1: " <<<"$2"; }                # the suite's line from a qa-run report
files_of() { cut -f1 "$1" | sort -u; }

lines=() status=OK

if [ $red -eq 0 ]; then
  for s in ${suites//,/ }; do
    hout=$(QA_RUN_LOG_DIR="$hl" "$run" "$head" --suites "$s" ${paths:+--paths "$paths"}); hrc=$?
    if [ $hrc -eq 0 ]; then lines+=("$(suite_line "$s" "$hout")"); continue; fi
    lines+=("$(suite_line "$s" "$hout")")
    hf="$hl/$s.failed"
    if [ ! -s "$hf" ]; then
      status=FAIL; lines+=("  no failed tests parsed (crash or env?), see $hl/$s.log"); continue
    fi
    in_base=$(files_of "$hf" | while read -r f; do [ -f "$base/$f" ] && echo "$f"; done | paste -sd, -)
    bf="$bl/$s.failed"; : >"$bf"
    [ -n "$in_base" ] && QA_RUN_LOG_DIR="$bl" "$run" "$base" --suites "$s" --paths "$in_base" >/dev/null
    # pre-existing: same file+case red on base, or a file-level failure whose file is red on base
    split=$(awk -F'\t' 'NR == FNR { line[$0] = 1; file[$1] = 1; next }
      { print ((($0 in line) || (NF == 1 && ($1 in file))) ? "P" : "R") "\t" $0 }' "$bf" "$hf")
    reg=$(sed -n 's/^R\t//p' <<<"$split") pre=$(sed -n 's/^P\t//p' <<<"$split")
    [ -n "$reg" ] && { status=FAIL; lines+=("$(fmt regression <<<"$reg")"); }
    [ -n "$pre" ] && lines+=("$(fmt pre-existing <<<"$pre")")
  done
else
  status="RED OK"
  mb=$(git -C "$head" merge-base HEAD "$(git -C "$base" rev-parse HEAD)")
  mapfile -t tests < <(git -C "$head" diff --name-only "$mb" HEAD |
    grep -E '\.(test|spec)\.[cm]?[jt]sx?$' | while read -r f; do [ -f "$head/$f" ] && echo "$f"; done)
  if [ ${#tests[@]} -eq 0 ]; then
    status="RED FAIL"; lines+=("red: no changed test files between $(git -C "$head" rev-parse --short "$mb") and HEAD")
  else
    tracked=() added=()
    restore() {
      [ ${#tracked[@]} -gt 0 ] && git -C "$base" checkout -q -- "${tracked[@]}"
      for f in "${added[@]}"; do rm -f "$base/$f"; done
    }
    trap restore EXIT
    for f in "${tests[@]}"; do
      if git -C "$base" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then tracked+=("$f"); else added+=("$f"); fi
      mkdir -p "$(dirname "$base/$f")"; cp "$head/$f" "$base/$f"
    done
    list=$(IFS=,; echo "${tests[*]}")
    s=${suites%%,*}
    QA_RUN_LOG_DIR="$bl" "$run" "$base" --suites "$s" --paths "$list" >/dev/null
    restore; trap - EXIT
    hout=$(QA_RUN_LOG_DIR="$hl" "$run" "$head" --suites "$s" --paths "$list"); hrc=$?
    red_files=$(files_of "$bl/$s.failed")
    for f in "${tests[@]}"; do
      if grep -qxF -- "$f" <<<"$red_files"; then lines+=("fails on base: $f")
      else status="RED FAIL"; lines+=("passes on base (does not catch the bug): $f"); fi
    done
    if [ $hrc -eq 0 ]; then lines+=("head: ok")
    else status="RED FAIL"; lines+=("head: $(suite_line "$s" "$hout")"); fi
  fi
fi

out=$(printf '[QA COMPARE] %s · %s\n' "$title" "$status"; printf '%s\n' "${lines[@]}")
[ "${status%% *}" = OK ] || [ "$status" = "RED OK" ] || out+=$'\n'"Logs: $root/"
printf '%s\n' "$out"
[ -n "$to" ] && printf '%s' "$out" | "$send" "$to" >/dev/null
[ "$status" = OK ] || [ "$status" = "RED OK" ]
