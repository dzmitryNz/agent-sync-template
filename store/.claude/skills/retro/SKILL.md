---
name: retro
description: Mines the transcripts of past Claude Code sessions in the current project for user corrections, repeated tool failures and expensive commands, then proposes memory notes (or skill edits) so the same mistakes stop repeating. Use when the user asks for a retrospective over past sessions, asks what mistakes keep repeating, wants lessons from session logs or history, or wants to update memory or CLAUDE.md from past work. Triggers: retro, retrospective, session review, recurring mistakes, learn from past sessions.
---

# /retro — learn from past sessions

Goal: turn mistakes that repeat across sessions into **memory**, not into a report.
A report is read once. Memory is loaded again at the moment it is needed.

**Works with:** Claude Code only. The script reads Claude Code transcripts
(`~/.claude/projects/<project>/*.jsonl`). Other agents store sessions in other formats.

**Needs:** Python 3.8+, no packages. `git` is optional (used to find the project root).

## 1. Collect signals

Run the script from this skill's `scripts/` folder (usually `~/.claude/skills/retro/scripts/`
or `.claude/skills/retro/scripts/` in the project), from inside the project:

```bash
python3 ~/.claude/skills/retro/scripts/mine.py --min-repeat 3
```

Options:

- `--project DIR` — the project to analyze. Default: git top level of the current directory.
- `-n N` — take the last N sessions. Default: all sessions since the previous retro
  (the date is kept in `state/<project>.last-run` in the skill folder); 40 if there is no date yet.
  The script says which window it used in the header.
- `--min-repeat N` — threshold for the repeated failures block (default 2).
- `--min-sessions N` — a Bash command shape must appear in at least N sessions to be listed
  in the expensive commands block (default 5).
- `--no-history` — do not read `~/.claude/history.jsonl`.
- `--mark` — write "now" as the date of the previous retro (see step 3).

`CLAUDE_CONFIG_DIR` is respected if you moved the Claude Code config folder.

The script prints three blocks:

1. **User corrections** — user messages that object to what the agent just did
   ("why did you", "revert", "I did not ask"), with the tool call that came right before.
2. **Repeated tool failures** — failed tool calls, reduced to a command "shape", so the same
   error from different sessions is counted together.
3. **Expensive commands** — output volume per tool and per Bash shape. Big output is context
   that every next step pays for.

Transcripts can be hundreds of MB. Do not read them directly; read them only through the script.
The script also reads `~/.claude/history.jsonl` (the user's prompts, no tool output) for
sessions outside the window, filtered by the project path.

**Other languages.** The built-in correction phrases are English. If the user writes to the
agent in another language, create `scripts/corrections.local.txt` with one regular expression
per line (`#` starts a comment), for example:

```text
# German
warum hast du
das habe ich nicht gesagt
```

One missing phrase can hide a whole pattern, so ask the user how they usually object.

## 2. Filter out noise — the main step

A candidate becomes memory only if it passes all four filters:

- **It repeats** — in at least two different sessions. One mistake is not a pattern.
- **The environment does not already say it** — if the rule is already in the tool description,
  in a schema or in `CLAUDE.md`, a memory note will not help: the agent did not fail from
  lack of knowledge. Drop it.
- **It is still true** — the transcript describes the past. Check that the problem still exists
  now: run the command again, check that the file, branch or option still exists.
- **It is a fact or a pitfall, not a procedure** — facts go to memory. A multi-step procedure,
  if it is really needed, belongs in a skill.

Before you create a note, search the memory folder (`grep -ril <topic>`). If a note on the topic
exists, **refine it**, do not create a second one.

## 3. Propose, do not write silently

Show the user a list of candidates. For each: what the pitfall is, how many times and in which
sessions it happened, and what you want to write (a new note or an edit to an existing one,
and where). Write only what the user approves. Otherwise memory fills with noise and nobody
reads it.

Where memory lives depends on the user's setup: `CLAUDE.md` in the project, Claude Code auto
memory (`~/.claude/projects/<project>/memory/`, index in `MEMORY.md`), or another notes file the
user names. Follow the format already used there. After writing, check that every path you
mention in a note exists.

When the user has gone through all candidates (even if nothing was written), save the date:

```bash
python3 ~/.claude/skills/retro/scripts/mine.py --mark
```

Do not mark earlier: a second run in the same retro would then see an empty window.

## 4. Findings that do not belong in memory

- **Missing infrastructure** (a service is not running, no index) — propose to fix the
  infrastructure, not to remember a workaround.
- **Repeated permission denials** — propose an allow rule in `.claude/settings.local.json` if the
  action is truly safe, or a note about the right tool to use instead.
- **Errors that were there before the session** (a broken build, failing tests) — not the agent's
  mistake and not memory. Mention them at most.
- **The same procedure is redone by hand again and again** — propose an edit to an existing
  skill: a skill applies itself every time, a memory note still has to be recalled.
- **The user keeps asking for something no tool can do** (a manual step in an external service) —
  propose to look for an MCP server for it, or sketch a new skill. Do not install anything
  yourself: give the reason (the pitfall, how often, what would close it) and wait for the user.
- **An expensive Bash shape in 5+ sessions** — a candidate for a small script or for an edit to
  the skill that tells the agent to run it. Estimate the saving before you propose it.

## Output

A list of candidates for the user, then (after approval) new or updated memory notes and the
`--mark` call. Example of one candidate:

```text
1. `npm test` run from the repo root fails (4 times, 3 sessions: 8a1c2e0f, 19bd77aa, c0ffee12).
   Tests only run from packages/api. Proposal: new note "tests-run-from-packages-api" in memory.
```

## Limits

- Claude Code transcripts only. The transcript format is not a public API; if a Claude Code
  update changes it, the script may find fewer signals. `scripts/test_mine.py` covers the parser.
- The script finds signals by text patterns. It does not understand meaning: you do the
  filtering in step 2.
