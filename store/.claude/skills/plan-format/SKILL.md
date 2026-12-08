---
name: plan-format
description: "Plan file format and task wrap-up rules: required plan fields, the `## Task spec` section with WHEN/THEN scenarios, [PM REQUEST] after ExitPlanMode, and the before-PR / tracker completion steps. Load before writing or updating a plan in ~/.claude/plans, before opening a PR, and when a task is done."
---

# Plan format and task wrap-up

A plan is more than checkboxes: the agent that picks up the task needs the context too.

```markdown
# <Task> — <what the changes are about>

**Date:** 2026-09-04
**Source:** review / tracker TASK-123 / bug analysis
**Implementation status:** code in worktree, not committed
**Herdr space:** api-cache
**Role panes:** PM = wAB:p1, Developer = wAB:p2, QA = wAB:p3, Review = wF2:p1

Branches:
- acme-api: `feat/<task>`
- acme-web: `feat/<task>`

PRs:
- [acme-api #12](link) — worktree `.worktrees/api-cache`
- [acme-web #34](link) — worktree `.worktrees/web-cache`

Deploy order: **API → WEB**. Don't merge the web app before the API — otherwise <what breaks>.

## Task spec

<Tracker description and relevant comments, screenshots in words, copied in; real ids/values;
answers from DB/Logs agents>

Scenarios (acceptance criteria; Review and QA check against them one by one):
- WHEN <precondition + action> THEN <observable result, where to see it>

## Before merge

### 1. <Short item title> — API #12 (required)

- [x] **API** — what exactly was done, in which file.
- [x] **API tests:** which cases are covered.
- [ ] **QA:** what to check manually.

<paragraph with the reason, if it is not obvious from the code>

## Open questions

- [ ] Q1: <question>; options: A) ... B) ...; recommended: A, because ... (blocks: item 2)
- [x] Q0: <question> → <answer>
```

`## Open questions` holds every decision that waits on the user, one line each, with a
`recommended:` option. Only the items named in `blocks:` wait; work on the rest goes on.
Format details: `agent-pm`, "Open questions".

Mandatory: date, implementation status (especially "not committed", otherwise the next agent will
look for a nonexistent commit), branches per repo (the `Branches:` list may stay empty when the plan
is created; add each branch as soon as it exists), PRs with worktrees, deploy order for cross-repo
tasks, a repo tag (**API** / **WEB** / a short repo name) before every item, a `## Task spec`
section. Tick items as you go, not at the end: the limit can cut you off at any moment.

The plan is the only input for role agents (Developer, Review, QA, DB, Logs, DevOps): they do not
open the tracker or other MCP sources, and role sessions may run without those MCP servers. So
whatever the task needs from the tracker goes into `## Task spec` in full, not as a link.

`**Herdr space:**` is the name of the space where the task runs: after `/clear` the `plan-resume.sh`
hook finds the plan by it and prompts the agent. So before `/clear`, append to the plan everything
that is not in the code and PR: answers from DB/Logs agents, decisions made, and rejected options
with the reason.

`**Role panes:**` is mandatory: every role pane the task uses (`<role> = <pane_id>`, with
`<host>:` for another host), the PM pane first; add a role as soon as a request goes to it. Pane
ids stay fixed while tab titles change, and after `/clear` or a compact this line is the only
record of which pane is which role. PM sits in `<ws>:p1`, the space's first pane, which is the one
`herdr-spaces` lists.

An `[agent-sync]` limit warning is a signal to first update the plan and write down where you
stopped and what the next step is, and only then continue. Plans sync between machines, so another
agent, on this computer or another one, will pick the task up.

When a plan is ready for ExitPlanMode, immediately write a ready `[PM REQUEST]` message for the PM
agent in chat (skill `agent-pm`): task link, plan path, repos, essence, steps, deploy order.
Do not include this block in the plan file.

## Before a PR and task completion ({{PROJECT_NAME}})

Before a PR (if behavior, config or deploy changes):

1. **Deploy actions** in the PR description: env, secrets, migrations, on which environments;
   ping DevOps if anything must be done by hand.
2. **Do not edit** a frozen checklist file if the repo has one: parallel PRs collide on a shared
   unreleased section.
3. **QA verification**: scenarios in the PR or as a comment on the linked tracker task, whichever
   your team's QA reads. Format: Precondition → Action → Expected → Where to observe.

If you use a tracker, right after the PRs are created leave **two separate short comments** on the
task, in plain English:

1. **PRs**: links to all PRs (repo + URL) with one short phrase each.
2. **QA verification**: the scenarios (one shared list for several PRs).

Do not add a third comment at task completion unless the QA steps changed; then edit the QA
comment in place. Do **not** write the deploy order on the tracker and do **not** duplicate Deploy
actions: those go only to the PR (and the cross-repo order, if the team records it there).
Without a tracker, skip these comments.

## Final task done message in chat

When the task is fully done (PRs open, review passed), the last chat message is exactly these lines,
as plain text, and nothing else:

```
<task title>
<tracker task URL>
<PR URL>
<PR URL>
```

- Bare URLs, one per line, no markdown links, no tables, no headings, no bullets.
- No "Done", no status, no test results, no leftovers, no questions. Anything extra (review
  findings, skipped minors) goes to the plan or the PR, not here.
- No tracker task: print "no task" in place of the task URL line.
- Send it only after every PR is out of draft (`gh pr ready` after the final review) AND the
  GitHub bot reviewer, if any, has answered and its comments are read and handled (fix, or reply
  in the thread). A draft PR, a pending review or unread bot comments mean the task is not done.
