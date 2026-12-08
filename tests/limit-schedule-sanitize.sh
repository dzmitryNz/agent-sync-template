#!/usr/bin/env bash
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEDULE="$ROOT/bin/limit-schedule.sh"
PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); printf '  ok %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }

TMP=$(mktemp -d)
export LIMIT_STATE_DIR="$TMP/limits"
mkdir -p "$LIMIT_STATE_DIR"
now=$(date +%s)
cat > "$LIMIT_STATE_DIR/usage-limits" <<EOF
SHARED_WEEK_PCT=100
SHARED_WEEK_RESET_TS=$((now - 600))
SHARED_FETCHED_AT=$((now - 9999))
EOF
bash "$SCHEDULE" sanitize-limits
grep -q 'SHARED_WEEK_PCT=0' "$LIMIT_STATE_DIR/usage-limits" && ok week zeroed || fail week zeroed
bash "$SCHEDULE" sanitize-limits
grep -q 'SHARED_WEEK_PCT=0' "$LIMIT_STATE_DIR/usage-limits" && ok idempotent || fail idempotent
rm -rf "$TMP"
printf '%d passed %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
