#!/usr/bin/env bash
# Tests for telegram-bridge.sh handle_update routing. Run: bash telegram-bridge.test.sh
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export TG_BRIDGE_SOURCE_ONLY=1 TG_STATE_DIR=$(mktemp -d) TG_BRIDGE_OWNER=1 TG_ENV=/nonexistent TG_ALLOWED_ID=123456789
default_prefix=$(unset TG_PREFIX TG_SPACE TG_BRIDGE_OWNER; source "$here/telegram-bridge.sh"; echo "$TG_PREFIX|$TG_SPACE")
export TG_BRIDGE_OWNER=1
source "$here/telegram-bridge.sh"

mock_spaces=$(mktemp)
cat >"$mock_spaces" <<'MOCK'
#!/usr/bin/env bash
if [ "$1" = send ]; then echo "sent	w9:p1"; exit 0; fi
if [ "$1" = list ]; then echo -e "host-a\tidle\tTelegram\tw9:p1\tclaude"; exit 0; fi
exit 1
MOCK
chmod +x "$mock_spaces"
export HERDR_SPACES=$mock_spaces

replies=''
tg_reply() { replies+="$2"$'\n'; }
remote_run() { :; }

fail=0
upd() { jq -nc --arg t "$1" --argjson f "$2" --argjson c "${3:-$2}" \
  '{update_id:1,message:{from:{id:$f},chat:{id:$c,type:"private"},text:$t}}'; }
check_reply() { # name, want substring
  case "$replies" in *"$2"*) echo "ok   $1"; replies='' ;;
  *) echo "FAIL $1: [$replies]"; fail=1; replies='';; esac
}

handle_update "$(upd 'to-host-a build the thing' 123456789)"
check_reply "forwards to host-a" "→ host-a/Telegram"

handle_update "$(upd 'hello' 123456789)"
[ -z "$replies" ] && echo "ok   no prefix ignored" || { echo "FAIL hello replied"; fail=1; }

TG_LIST_CMD="echo TABLE"
handle_update "$(upd 'to-host-a list spaces' 123456789)"
check_reply "list spaces" "TABLE"
unset TG_LIST_CMD

TG_ALLOWED_ID= handle_update "$(upd 'to-host-a hi' 123456789)"
[ -z "$replies" ] && echo "ok   empty TG_ALLOWED_ID ignores all" || { echo "FAIL empty allowed id replied"; fail=1; }

want="to-$(hostname -s | tr '[:upper:]' '[:lower:]')|Telegram"
[ "$default_prefix" = "$want" ] && echo "ok   default prefix/space from hostname" || { echo "FAIL default=[$default_prefix] want=[$want]"; fail=1; }

export TG_BRIDGE_OWNER=0
source "$here/telegram-bridge.sh"
tg_reply() { replies+="$2"$'\n'; }
remote_run() { :; }
poll_allowed && { echo "FAIL legacy poll without owner+space"; fail=1; } || echo "ok   legacy no poll without space"
export TG_BRIDGE_OWNER=1
poll_allowed && echo "ok   owner always polls" || { echo "FAIL owner poll"; fail=1; }

[ "$(backoff_for '{"ok":false,"error_code":409}')" = 60 ] && echo "ok   409 backoff" || fail=1

me=$(hostname -s | tr "[:upper:]" "[:lower:]")
handle_update "$(upd "to-$me hi" 123456789)"
[ -f "$TG_STATE_DIR/pending-w9_p1" ] && echo "ok   local marker" || { echo "FAIL marker"; fail=1; }

exit $fail