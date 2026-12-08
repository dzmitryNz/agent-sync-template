#!/usr/bin/env bash
# Grok SessionStart. plan-resume.sh only speaks when source=clear; Grok maps
# /new and /clear to source=new (Claude's clear/startup never match). SessionStart
# on Grok reads only top-level systemMessage — plain text is ignored.
set -u

command -v jq >/dev/null 2>&1 || exit 0

payload="$(cat 2>/dev/null)"
event="$(jq -r '.hook_event_name // ""' <<<"$payload" 2>/dev/null)"
[ "$event" = SessionStart ] || exit 0
source="$(jq -r '.source // empty' <<<"$payload" 2>/dev/null)"
[ "$source" = new ] || exit 0

sid="$(jq -r '.session_id // .sessionId // ""' <<<"$payload" 2>/dev/null)"
[ -n "$sid" ] && [ "$sid" != null ] || sid=""

bin="$(dirname "$(readlink -f "$0")")"
text="$(jq -nc --arg s "$sid" \
  '{hook_event_name:"SessionStart", source:"clear", session_id:$s}' \
  | "$bin/plan-resume.sh" 2>/dev/null)"
[ -n "$text" ] || exit 0

jq -nc --arg t "$text" '{systemMessage:$t}'
exit 0
