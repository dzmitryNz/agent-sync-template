# Telegram relay (optional)

This is an optional feature. Nothing else in agent-sync needs it. It needs its own env file with a
bot token and your numeric Telegram user id; neither is stored in this repository.

One poller on an always-on relay host routes Telegram messages to the herdr spaces on your agent
hosts through `herdr-spaces.sh send`.

## Setup

1. Create a bot with BotFather. Copy `relay/telegram.env.example` to
   `~/.claude/channels/telegram/.env` on the machine you install from, fill in the placeholders,
   `chmod 600`. Optionally do the same for `~/.config/herdr-notify.env` from
   `relay/herdr-notify.env.example`.
2. Install from a machine with an agent-sync checkout. `RELAY_SSH` and `AGENT_HOSTS` are required,
   there are no defaults:

```bash
RELAY_SSH=jdoe@myserver AGENT_HOSTS=host-a,host-b bash ~/.agent-sync/bin/install-telegram-relay.sh
systemctl --user disable --now telegram-bridge.service   # on each agent host: one poller per token
```

3. The reply hook is already wired by the template `store/.claude/settings.json` (a `Stop` hook running
   `~/.claude/hooks/telegram-bridge-stop.sh`; it does nothing without a pending Telegram marker). Nothing to do on an agent host that uses the template settings.

Optional: `HERDR_LIMITS_HOST` (an agent host whose limits are added to `list spaces`) and
`HERDR_LIMITS_TZ` (timezone of the reset times, default: the system timezone).

## Bot commands

| Message | Action |
|---------|--------|
| `to-host-a how is it going?` | to the default space (`Telegram`) on host-a |
| `to-host-a/QA: status` | to space QA on host-a |
| `to-host-b/Developer ping` | to host-b (through tailcat when plain SSH is not available) |
| `to-host-a list spaces` | table of all hosts |

Only the Telegram user id in `TG_ALLOWED_ID` is served, in a private chat. An empty
`TG_ALLOWED_ID` ignores every message.

## Files on the relay host

- `~/.claude/hooks/`: relay scripts
- `~/.claude/channels/telegram/.env`: token, `TG_ALLOWED_ID`, `TG_BRIDGE_OWNER=1`
- `~/.config/herdr-notify.env`: blocked agent to Telegram
- `~/.agent-sync/sessions/<host>/relay-stub.json`: only `home`, used for SSH
- `~/.config/herdr-hosts.conf` and `~/.local/bin/tailcat`: hosts reachable only through tailcat

The answer goes back to Telegram from the Stop hook `telegram-bridge-stop.sh` on the agent host.
