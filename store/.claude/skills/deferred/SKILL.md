---
name: deferred
description: "Weekly sweep of postponed work on this host, scoped to the current project: the do-later file in the project memory dir and phrases in sessions where the agent or the user put work off (\"separate task\", \"follow-up\", \"for later\"); optionally open plan items and unanswered session endings. Produces a short triaged list with a recommended action per item; the user decides. Use when the user asks what was left unfinished or postponed, wants to spend leftover limit on useful work, or during a weekly review. Triggers: what was postponed, leftovers of the week, what did I forget, do-later, deferred, weekly sweep."
---

# /deferred — what was put off this week

Goal: a list the user can act on in 5 minutes, not a dump of transcripts.

## 1. Collect candidates (script, not the model)

```bash
python3 -B ~/.claude/skills/deferred/scripts/sweep.py --days 7 [--exclude <current session id>] [--all] [--everything]
```

Scope comes from the cwd: the nearest parent folder whose memory dir
(`~/.claude/projects/<key>/memory/`, key = the folder path with `/` and `.` replaced by `-`, the
`PROJECT_KEY` of `bin/lib/project-env.sh`) has a `do-later.md`. `PROJECT_KEY` in the environment is
the fallback when the cwd is outside the project root. The script shows only that project: its
do-later file, its sessions, other-host sessions from its paths, plans named `<project>-*`. So
work sessions do not see personal items and the other way round. Outside every such folder it
exits with an error. `--everything` shows all do-later files and sessions; use it only when the
user asks for it outside a work session.

Transcripts weigh hundreds of MB a week; never read them directly. Default output:
- do-later items of the current project (see above);
- **agent put off**: the agent's own "separate task / follow-up / for later";
- **user put off**: the user's "later / follow-up / separate task";
- other hosts: the last user prompt from agent-sync session metadata.

`--all` adds plans with open items, sessions that ended on a question, abandoned sessions (noisier).
The script skips subagent files, task notifications, pasted content, relayed agent messages and
herdr role-agent sessions (`[DEV REQUEST]` etc.).

Transcripts live only on the host where the session ran. For full coverage run the skill on each host
(see `remote-agents` to ask the agent on the other host).

### Stale memory (project scope)

```bash
~/.agent-sync/bin/memory-stale.sh --mark
```

It marks memories whose paths or scripts are gone (`stale:` in metadata, `[stale]` on the
MEMORY.md line) and clears the mark once they exist again. Add each printed line to the report as
an item: **fix** (update the path in the memory) or **archive**
(`~/.agent-sync/bin/memory-archive.sh <name> --reason "..."` or `<name> <new-name>`).

## 2. Triage — the main step

For each candidate decide one of:
- **noise**: "later" as a time word ("a later message"),
  a follow-up that the same session then did ("follow-ups are done"), a question the next
  session already answered. Drop silently.
- **probably done**: check cheaply only when one command settles it (`gh pr view N --json state`,
  plan checkbox, `git log -1` in the repo). Do not open transcripts to verify every item.
- **open**: keep.

To read the context of one item: `rg -n '<phrase>' ~/.claude/projects/*/<session>.jsonl | head -3`,
then `sed -n` around the hit. Never `cat` a transcript.

Merge duplicates (the same worktree cleanup asked in 3 sessions is one item).

## 3. Report

Group by project, most valuable first, at most ~15 items; give a count of the rest. Per item:
what is open (one line), date, where (`session 8456959a` in `<cwd>`, or the plan file), and a recommendation:
**do now** (fits the leftover limit), **task** (your task tracker), **do later**, **drop**.
Resume a session with `claude --resume <id>` from its cwd.

The user decides. Do nothing beyond the report until they choose.

## 4. After the user chooses

- **do later**: append to the current project's do-later file in the format below.
- Do-later item done or dropped: delete its line (git history of agent-sync keeps it).
- **task**: add to the project's task list, not to do-later.md.

## Do-later files

`~/.claude/projects/<key>/memory/do-later.md`, synced with project memory (for this project:
`~/.claude/projects/$PROJECT_KEY/memory/do-later.md`). There is no global file. A new project
group gets its own file when its items must stay apart: create it with the same header.

Side tasks that came up during other work. One line each, newest at the bottom:

```markdown
- [ ] 2026-10-24 acme: rotate the staging API key (session e28357ca)
```

Date, project, what to do, where it came from. Synced by agent-sync.
