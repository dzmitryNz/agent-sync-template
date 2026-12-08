#!/usr/bin/env bash
# Minimal Telegram relay on a separate always-on host (no full agent-sync). Run on a machine with your agent-sync checkout.
# OPTIONAL feature: needs ~/.claude/channels/telegram/.env here (see relay/telegram.env.example).
#   RELAY_SSH=jdoe@myserver AGENT_HOSTS=host-a,host-b bin/install-telegram-relay.sh
# RELAY_SSH (user@host of the relay) and AGENT_HOSTS (comma list of agent hosts) are required.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
RELAY_SSH=${RELAY_SSH:-}
AGENT_HOSTS=${AGENT_HOSTS:-}
[ -n "$RELAY_SSH" ] && [ -n "$AGENT_HOSTS" ] || {
  echo "install-telegram-relay: set RELAY_SSH (user@relay-host) and AGENT_HOSTS (host-a,host-b)" >&2
  exit 2
}
SRC_HOOKS=$ROOT/store/.claude/hooks
HOOKS=(
  telegram-bridge.sh
  telegram-bridge-stop.sh
  herdr-spaces.sh
  herdr-agent-send.sh
  herdr-pane-send.sh
  herdr-host-ping.sh
  herdr-relay-list.sh
  herdr-limits-footer.sh
)

say() { printf '%s\n' "$*"; }
remote() { ssh -o BatchMode=yes "$RELAY_SSH" "$@"; }

say "== relay target: $RELAY_SSH =="
remote 'mkdir -p ~/.claude/hooks ~/.claude/channels/telegram ~/.config/tailcat ~/.local/bin ~/bin/lib'
for f in "${HOOKS[@]}"; do
  scp -q "$SRC_HOOKS/$f" "$RELAY_SSH:~/.claude/hooks/$f"
  remote "chmod +x ~/.claude/hooks/$f"
done
scp -q "$ROOT/bin/herdr-notify.sh" "$RELAY_SSH:~/bin/herdr-notify.sh"
scp -q "$ROOT/bin/lib/compat.sh" "$RELAY_SSH:~/bin/lib/compat.sh"
remote 'chmod +x ~/bin/herdr-notify.sh'

if [ -x "$HOME/.local/bin/tailcat" ]; then
  scp -q "$HOME/.local/bin/tailcat" "$RELAY_SSH:~/.local/bin/tailcat"
  remote 'chmod +x ~/.local/bin/tailcat'
fi
if [ -r "$HOME/.config/herdr-hosts.conf" ]; then
  scp -q "$HOME/.config/herdr-hosts.conf" "$RELAY_SSH:~/.config/herdr-hosts.conf"
  remote 'chmod 600 ~/.config/herdr-hosts.conf'
fi
if [ -r "$HOME/.config/tailcat/known_hosts" ]; then
  scp -q "$HOME/.config/tailcat/known_hosts" "$RELAY_SSH:~/.config/tailcat/known_hosts"
fi

remote 'mkdir -p ~/.agent-sync/sessions'
IFS=',' read -ra H <<<"$AGENT_HOSTS"
for h in "${H[@]}"; do
  h=${h// /}
  [ -n "$h" ] || continue
  home=$(jq -r '.home // empty' "$HOME/.agent-sync/sessions/$h"/*.json 2>/dev/null | sort -u | head -1)
  [ -n "$home" ] || home=/home/$USER
  remote "mkdir -p ~/.agent-sync/sessions/$h"
  printf '{"home":"%s","host":"%s","relay_stub":true}\n' "$home" "$h" |
    ssh "$RELAY_SSH" "cat > ~/.agent-sync/sessions/$h/relay-stub.json"
done

if [ -r "$HOME/.claude/channels/telegram/.env" ]; then
  {
    grep -v '^TG_BRIDGE_OWNER=' "$HOME/.claude/channels/telegram/.env" || true
    echo 'TG_BRIDGE_OWNER=1'
  } | ssh "$RELAY_SSH" 'cat > ~/.claude/channels/telegram/.env && chmod 600 ~/.claude/channels/telegram/.env'
else
  say "WARN: no ~/.claude/channels/telegram/.env on this host — create on the relay from relay/telegram.env.example"
fi

if [ -r "$HOME/.config/herdr-notify.env" ]; then
  scp -q "$HOME/.config/herdr-notify.env" "$RELAY_SSH:~/.config/herdr-notify.env"
  remote 'chmod 600 ~/.config/herdr-notify.env'
elif [ -r "$HOME/.claude/channels/telegram/.env" ]; then
  # shellcheck disable=SC1090
  set -a; . "$HOME/.claude/channels/telegram/.env"; set +a
  if [ -n "${TELEGRAM_BOT_TOKEN:-}" ] && [ -n "${TG_ALLOWED_ID:-}" ]; then
    printf 'TELEGRAM_BOT_TOKEN=%s\nTELEGRAM_CHAT_ID=%s\n' "$TELEGRAM_BOT_TOKEN" "$TG_ALLOWED_ID" |
      ssh "$RELAY_SSH" 'cat > ~/.config/herdr-notify.env && chmod 600 ~/.config/herdr-notify.env'
    say "Created herdr-notify.env on the relay (chat id = TG_ALLOWED_ID)"
  fi
else
  say "WARN: no herdr-notify.env — create on the relay (same token + TELEGRAM_CHAT_ID)"
fi

remote 'mkdir -p ~/.config/systemd/user'
scp -q "$ROOT/relay/systemd/telegram-bridge.service" "$RELAY_SSH:~/.config/systemd/user/telegram-bridge.service"
scp -q "$ROOT/relay/systemd/herdr-notify.service" "$RELAY_SSH:~/.config/systemd/user/herdr-notify.service"
scp -q "$ROOT/systemd/herdr-notify.timer" "$RELAY_SSH:~/.config/systemd/user/herdr-notify.timer"

say "== smoke test from the relay =="
smoke_host=${H[0]// /}
remote "~/.claude/hooks/herdr-spaces.sh list $(printf '%q' "$smoke_host") | head -5" || say "WARN: herdr-spaces failed (check ssh from the relay to the agent host)"

remote 'systemctl --user daemon-reload && systemctl --user enable --now telegram-bridge.service herdr-notify.timer'
say "== enabled telegram-bridge + herdr-notify on the relay =="
say "On each agent host run: systemctl --user disable --now telegram-bridge.service ; pkill -f telegram-bridge.sh || true"