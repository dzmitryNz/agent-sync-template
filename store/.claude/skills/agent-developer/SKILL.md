---
name: agent-developer
description: "Implementation protocol between agents: how to hand an agreed plan over for implementation to the standing agent in herdr space \"Developer\" and what the implementer itself does. Use when an agent needs implementation work done by another session, when a dev request arrives from another agent (a message starting with [DEV REQUEST]), or when the user asks to implement a plan as the developer agent in space Developer. Triggers: hand off for implementation, pass to Developer, DEV REQUEST, I am the developer agent, implement the plan."
---

# Implementation between agents

The implementer is a standing agent in the herdr space **Developer**. Like the reviewer
(the agent-review skill), it is one agent for all repositories — there is no separate one per
service.

## Role host

The role has no permanent host. The requester looks for it on its own machine —
`herdr-spaces list`, a space with label `Developer`/`Developer-N` and `agent_status: idle`.

Take an agent on **another host** only if the host was named by the user (in chat or via the
`Hosts:` field of a request from PM). If the role is not available locally and no host is named,
do not search other machines; tell the user which space to add (use a space that already exists; do not create one unless the user asked).

**Status of a named host** — from the cache that the systemd timer `herdr-host-ping.timer`
refreshes every 5 minutes (no ssh or tokens are spent on it):

```bash
cat ~/.cache/herdr-hosts/<host>.status     # <UTC time>\t<STATUS>\t<details>
```

`STATUS`: ok | busy | no-space | ssh-auth | ssh-down | herdr-down. The busyness of a specific
space is visible in the spaces field (`Developer=idle`). If the file is missing or its time is older than 15 minutes —
run `~/.claude/hooks/herdr-host-ping.sh <host> Developer` by hand once (exit code 0 = OK to send)
and tell the user about the timer. `busy` — wait for idle. `ssh-auth` — Tailscale SSH asks for
re-authorization via a link from the output: only the user does this; tell them and stop.
`ssh-down`/`herdr-down` — report to the user, do not take over the role's work yourself.

**Request to another host** — via ssh over Tailscale (preamble from the `remote-agents` skill:
user from `jq -r .home ~/.agent-sync/sessions/<host>/*.json`,
the `P=` line below: `XDG_RUNTIME_DIR` on Linux, Homebrew `herdr` on macOS):

```bash
P='[ -d /run/user/$(id -u) ] && export XDG_RUNTIME_DIR=/run/user/$(id -u); PATH=$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH; herdr'
ssh <user>@<host> "$P workspace list"                   # label → workspace_id, agent_status
ssh <user>@<host> "$P pane list --workspace <id>"
ssh <user>@<host> "$P agent prompt <pane_id> '[... REQUEST] ...'"   # no --wait over ssh
```

**`From` always includes the host**: `From: <host>:w7:p2`. The implementer replies the same
way: if the host in `From` is not its own — `ssh <user>@<host> "$P agent prompt <pane> ..."`,
otherwise a local `herdr agent prompt`. Read a `From` without a host as "the same host
as the sender", but always write the host in new requests.

Local paths in the request (worktree, plan) are valid only on the implementer's host:
the plan comes from the synced `~/.claude/plans/`, the code — by branch/PR, not by path.

## Model — check before any action

This role requires **Sonnet 5** (`claude-sonnet-5`). The current session's model is stated in the system
prompt ("You are powered by the model named ...").

A different model still runs this role. Name it in the confirmation line as `Model: <name from the system prompt>`. The id above is a preference, not a gate: do not stop, and do not ask for a model switch, only because the id differs.


In Cursor the role runs on `composer-2.5-fast` (the gate is the `Model` line in `cursor-agent about`),
like DevOps, QA and Logs; DB runs there on Claude Opus 5 Medium. Give a Cursor implementer only
mechanical work from an executor plan; diagnostics and architecture go to a Claude implementer
(section "Delegating to ralphex-cursor" in `~/.claude/CLAUDE.md`). The final review round is always Claude.

Model preference and the optional `~/.cache/agent-roles/any-model` flag are in `AGENTS.md` ("Role models").


## Self-assignment in an empty window

If this skill is invoked by an agent in an **empty session** — no incoming
`[DEV REQUEST]` in the prompt and no other current task in the context (a fresh
chat just started in space Developer) — this is the way to assign the agent as
the implementer: it confirms the role in one line and does nothing else
until a `[DEV REQUEST]` arrives in this same pane. Do not read other people's plans and do not
start work on its own initiative.

If the context is non-empty (there is history, the incoming text starts with
`[DEV REQUEST]`/`[DEV BLOCKED]`, or it is an ordinary invocation by the user outside this protocol) —
this is not self-assignment but the ordinary protocol branch below; the "empty window"
condition is checked once on the first invocation of the skill in a session, not on
every message.

### Name your space

On self-assignment the agent gives the workspace the right label itself — the user does not need to
rename it by hand:

First run `~/.claude/hooks/herdr-role-label.sh Developer`. `tab:Developer` = this pane is not the first one in its space (a role tab in a task space): the helper named the tab, the hook keeps `Developer · <branch>` there; do **not** rename the workspace, its label belongs to the PM pane `<ws>:p1`. `space` = rename the workspace as below. `skip` = no herdr, skip the step.

```bash
herdr-spaces me          # current label
herdr-spaces list                              # is there already another space with label "Developer"
herdr workspace rename $HERDR_WORKSPACE_ID Developer
```

If the label is already `Developer` or `Developer-<something>` — do nothing. If `Developer` is already held by
**another** workspace (a second instance for a parallel task) — take a
task slug or the next number: `Developer-<task>`, `Developer-2`, ... Do not create two spaces with the same label:
requests pick an agent by label and status. Without `HERDR_ENV=1` (the session is not in herdr) skip the step
and mention this in the role's confirmation line.


## How to hand over a plan for implementation

```bash
herdr-spaces list                      # workspace_id of the entry with "label":"Developer"
herdr pane list --workspace <id>          # the pane with the agent (one per workspace)
~/.claude/hooks/herdr-handoff.sh <pane_id> agent-developer "[DEV REQUEST] ..."
```

**Always send through `herdr-handoff.sh`, never as three separate `agent prompt` calls.** The script does `/clear` → `/<skill>` → waits until the pane is quiet → sends the request → checks that the request is visible in the pane (one retry). Separate prompts lose the request: `--wait` returns before `/clear` or the skill load is really finished, and the request is swallowed. Exit 0 = the request is visible in the pane; exit 1 = tell the user, do not assume it arrived. `--no-clear` (first argument) continues a previous task in the same pane; a non-claude pane (Cursor, mimo) gets the request directly. Multi-line request: pass it on stdin (`<<'EOF'`). On another host run the same script over ssh with the `remote-agents` preamble (`XDG_RUNTIME_DIR` when `/run/user/<uid>` exists, `~/.local/bin` and Homebrew in PATH).

**`/clear` before the request.** The implementer does not need past tasks, and each of its turns
re-reads them again: context above 150k is more than half of the weekly limit. The first two steps of the script — only if the pane in `pane list` has `"agent":"claude"` and the request does not
continue a previous one in the same pane (review fixes of the same plan). After `/clear` the role
is assigned again via `/agent-developer`, not by the request tag. From another host —
the same script over ssh. 
**Multiple instances.** Spaces are looked up by label `Developer` and `Developer-N`; in `herdr-spaces list`
each has an `agent_status`. Take the one that is `idle`. If all are `working` — do not send to
a busy one (the request would wedge into someone else's context): queue the request and send it
when an instance becomes `idle`; several requests — one at a time, in dependency order.
Do not create or ask for a new space unless the user says so (use a space that already exists; do not create one unless the user asked).

**Without `--wait`.** Implementation takes many steps (TDD, tests, commit, PR) and
does not fit a reasonable timeout — no need to wait, the implementer sends
the result to the pane from `From` itself when done. If the role is silent longer than reasonable —
a one-off `herdr-pane-reply <pane>` instead of `herdr pane read` (not a Monitor loop: an old RESULT on screen gives a false exit).

### Own instance for a task (only on the user's instruction)

By default — the existing `Developer`/`Developer-N`; when busy, a queue
(use a space that already exists; do not create one unless the user asked). Spawn an implementer for a task only if the
user explicitly said to create a space. Then the requesting agent:

```bash
# 1. workspace with cwd in the repository's git root (not {{PROJECT_ROOT}}/) and a meaningful label
herdr workspace create --cwd {{PROJECT_ROOT}}/<repo> --label Developer-<task> --no-focus
#    from the JSON take .result.workspace.workspace_id and .result.root_pane.pane_id

# 2. Claude in this pane, role model — Sonnet 5
# agent name: [a-z][a-z0-9_-]{0,31}
herdr agent start dev-<task> --kind claude --pane <pane_id> -- --model sonnet --settings "$HOME/.claude/roles/role.settings.json" --strict-mcp-config --mcp-config "$HOME/.claude/roles/codegraph.mcp.json"  # role on Sonnet 5

# 3. the role and the request in one delivery
~/.claude/hooks/herdr-handoff.sh --no-clear <pane_id> agent-developer "[DEV REQUEST] ..."
```

`<task>` is a short task slug (`task-1-forgot-password`), also used in the agent
name. The label is already set at creation, so the "Name your space" step
changes nothing for the implementer.

**Lifecycle.** The instance lives while the "implementation → review →
review fixes" cycle runs: send fixes for a `[REVIEW RESULT]` as the same `[DEV REQUEST]`
to the same pane — the task context is there. When the PR is handed to the user and no fixes
are expected — `herdr workspace close <workspace_id>`: close only what you
created yourself (the herdr skill — safety rules). Do not touch the worktree and branch, the PR
needs them. Without the user's instruction — only the shared `Developer`/`Developer-N`.


### Request

```
[DEV REQUEST]
Plan: ~/.claude/plans/<plan>.md
Task: ClickUp <task-id>          # id for branch/PR naming only; the spec is in the plan
Repo: acme-api                   # where to work, if not obvious from the plan
From: w7:p2                      # your own $HERDR_PANE_ID — where to send the result
Focus: postgres side only   # optional — narrow/confirm scope
```

- **Only an agreed plan.** Not a one-line "do X" — the plan must already
  exist (a file in `~/.claude/plans/`, a plan that changes architecture says so)
  and, if it is a TDD task, contain a tests section and `## Task spec`. No plan — write
  it first, then hand it over. The Developer session has no ClickUp MCP: what the plan does
  not say, the implementer asks via `[DEV BLOCKED]`, it does not look it up in ClickUp.
- **`From`** is mandatory — without it the implementer does not know where to return the result,
  and it will stay in its own chat, where the requesting agent will not see it.
- **`Repo`** — if the plan does not name the repository unambiguously (cross-repo
  tasks, a plan in the shared `~/.claude/plans/`).

## Implementer's work (Developer)

1. Read the plan at the path from `Plan`. The plan is the specification; if during
   implementation an architectural decision surfaces that the plan does not cover
   (not "what to name the method" but "how to do it at all") — do not invent it, write
   the question to the `From` pane and wait for an answer instead of guessing.
2. The checkout is shared — work in a separate git worktree
   (work in a worktree, not the shared checkout), not in the main checkout: adjacent
   sessions stash other people's changes. Create the worktree with one command, not by hand:
   `wt-new <repo> <task> --branch <branch>` (fetch, a new branch from fresh
   `origin/develop` or an existing one from origin, `node_modules` via pnpm;
   the last output line is the path). All worktrees — only in
   `{{PROJECT_ROOT}}/.worktrees/<short>-<task>`: not inside the repository,
   not next to the checkout and not in an agent's temporary/private folder. Do not
   symlink the main checkout's `node_modules`. After switching branches in the worktree —
   `wt-install`. The path must
   be such that any other agent on this host (the reviewer, a second
   Developer request) can enter it simply by the path from the report — not search through
   a specific session's private `/tmp`/home directories.
3. Tests per the plan's "Tests" section: write the tests first, then the minimal
   implementation. **Do not run tests yourself** (unit or integration): only QA runs them.
   Type-check, lint and prettier for the pre-commit hook are allowed. List the test files in
   `[DEV RESULT]`; the requester sends `[QA REQUEST]` for RED (on the base branch) and GREEN
   (on the head). Integration tests that need a DB you do not have — skip and say so, do not
   ask for remote DB access.
4. Tick the plan's checkboxes as you go (the file on disk, edit
   directly) — not at the end: the plan is synced between machines, another agent
   may pick it up.
5. Follow the target repository's `CLAUDE.md`/`AGENTS.md`: session log in
   `logs/`, pre-commit hooks, PR template (the PR body follows the repo template).
6. Commit → push the branch → `gh pr create --draft` with a body per
   `.github/pull_request_template.md`, **without** its `## QA verification` section: QA steps
   go only to the tracker, so put them into `[DEV RESULT]`. **Always draft**
   (keep the PR draft until local rounds are finished): GitHub review bots (Bugbot and others) burn
   the limit on ready PRs, while the local `agent-review` finds the same things earlier.
   Ready (`gh pr ready`) is taken by the requesting agent / PM **only after**
   a clean local review round — not by Developer. **Do not merge yourself**
   (do not merge or approve your own PR) and do not request review yourself on the user's behalf — that is
   decided by the requesting agent or the user.
7. **Self-check before `[DEV RESULT]`, and again after every fix round.** These are the
   most frequent `agent-review` findings: the reviewer catches them, the author did not.
   Go through the final diff (`git diff --stat origin/{{PROJECT_BASE_BRANCH}}...`, then
   per file), not through memory of what you meant to do:
   - PR body and the QA steps in `[DEV RESULT]`: every claim matches the **final** diff, not the first
     iteration; after a fix round the body is updated too (the PR body must match the final diff);
   - comments, JSDoc and `docs/**` next to every changed place still say the truth
     (update comments next to the change);
   - the same fix in sibling branches and copies: the other path (standard vs custom,
     list vs drawer, the second copy of a SQL const) — `rg` for the pattern;
   - tests check behavior, not the mock chain or SQL substrings
     (a test must not only mirror the implementation);
   - a check and a write that depend on each other: one transaction or the condition
     inside the `UPDATE ... WHERE`, not a separate SELECT first;
   - migrations must be idempotent, and you check that idempotency before the result:
     a second run is a no-op (guards for existing columns, indexes, and rows). Also
     follow the repo README (online DDL);
   - every QA step: the precondition can be built on normal data/UI, the mode or role is
     named (My/All, observer/dispatcher), the expected result holds at the edges
     (buckets, caps, null rows);
   - claims about prod data or outside callers ("never NULL", "no other service calls
     this"): back them with evidence (DB agent, `rg` over the repos) or hedge them
     ("no NULLs seen on dev");
   - a fetch that can start again before the last one ends (effect deps change, Refresh,
     switching the selected row/chat, a poll next to a Save): a request-seq or
     `AbortController` guard, so a late response cannot overwrite newer state.
   Then, after every push, run the **claim check**: spawn a fresh `Agent`
   (`model: sonnet`) with the PR body (`gh pr view N --json body`), your QA steps and the worktree path.
   Its task, against the code at HEAD:
   - each claim in the body and each QA step; comments/JSDoc next to every changed hunk;
   - each new or changed test: would it still pass if the changed production line were
     reverted? Flag tests that read source text (`toString()`), mocks that repeat the
     production logic, `where()`/query mocks that ignore their arguments, order-blind asserts;
   - the evidence the repo's `CLAUDE.md`/`AGENTS.md` asks for this kind of change is in the
     PR (for example before/after `EXPLAIN` for a new or changed query, a session log for a
     code commit).
   It returns only what the code does not back, with file:line. Give it the code, not your
   explanation of it. Fix what you find before the result, not as a note in it; write
   "Claim check: N found, fixed" in `[DEV RESULT]` ("Claim check: n/a (no push)" when
   nothing was pushed). A hook (`dev-result-claim-check.sh`) blocks a `[DEV RESULT]` that
   names a PR without this line.

## Reply

When everything is ready — the implementer **itself**, without waiting to be polled, sends the result to the pane
from `From`:

```bash
~/.claude/hooks/herdr-pane-send.sh <pane_id from From> "[DEV RESULT] Plan: <plan>.md

PR: https://github.com/{{PROJECT_GIT_ORG}}/<repo>/pull/NNN (draft)
Worktree: .worktrees/api-cache (branch feat/...)
Tests (not run, for QA): tests/unit/... , tests/unit/...
QA steps (for the tracker, plain English, UI only): 1. Precondition ... Action ... Expected ... Where to observe ...
Plan checklist: closed / partially (what is left and why)
Deviations from the plan: ... (or "none")
Not verified: plan scenarios and claims the code alone does not confirm (UI not opened, prod data shape, a path no test covers), or "none""
```

`Not verified` is not about tests not being run (only QA runs them). It names what nobody has
confirmed yet, so PM can route it to QA steps instead of assuming it works.

In `[DEV RESULT]` explicitly write `(draft)` next to the URL: the requester must not
take the PR out of draft before a clean `[REVIEW RESULT]`.

Via the helper, not a bare `pane send-text` + `send-keys Enter` pair: with Cursor, after that pair
a copy of the text stays in the input field and gets glued to the next message to this pane.
The helper sends `herdr agent prompt`, and on `agent_not_ready` (a pane without a named
agent, e.g. mimo) falls back to send-text.

`--wait` is not needed — the requesting agent decides itself what to do with the result
(request review, rework, report to the user). The same text remains in the
implementer's chat — the user can read it there too.

If a blocking question arises during implementation (an architectural
fork, the plan diverges from the current code) — do not wait until the end: `[DEV
BLOCKED]` to the same `From` pane with a concrete question, plan status as is.

## After DEV RESULT — what the requesting agent does

As soon as `[DEV RESULT]` arrives with PR link(s) — without waiting for
the user to ask, immediately (if the task has a ClickUp ticket):

1. Two short comments on the task: one with the PR link(s) (and the deploy order,
   if there are several PRs and they depend on each other), the second — QA steps
   in plain English, with no technical breakdown. Format — `clickup-comments-two-short`
   (exactly two comments, no more).
2. `[QA REQUEST]` with the test files from `[DEV RESULT]`: RED on the base, GREEN on the
   head. A failure goes back to the same Developer pane.
3. `[REVIEW REQUEST]` to `Review` for each PR — the plan and order are the same as
   in "How to hand over a plan for implementation" of this skill.

This is not the implementer's work (Developer in another worktree may not know about the
ClickUp ticket and the comment convention) — these steps are done by the requesting agent
that received `[DEV RESULT]`. The ClickUp step may be skipped only if the task is not
linked to ClickUp or the user explicitly asked otherwise.

## Boundaries

- Do not expand the plan's scope on your own initiative (extra tests, refactoring
  nearby, "fixed while I was at it") — the plan outlines this explicitly
  (do not split one finding into scope nits — the same logic in reverse: do not
  do anything beyond what was asked).
- Reviewing your own work does not count as review: after the push the PR goes to `Review`
  (`[REVIEW REQUEST]`), not "I reread the diff". All test runs, including your own task's tests,
  are QA's work (the requester sends `[QA REQUEST]`); the stand —
  `[DEVOPS REQUEST]` to DevOps; database queries — `[DB REQUEST]` to DB.
- In GitHub and ClickUp — only what the plan/user asked for: the PR and, if the plan provides for it,
  comments per the convention (follow the repo's post-PR checklist,
  two short tracker comments, PR links and QA steps). Nothing beyond — do not post to GitHub or the tracker unless asked.
- Approval and merge are not yours (do not merge or approve your own PR).
- Do not call `gh pr ready` — draft holds the local review rounds; ready
  is taken by the requester / PM after `Verdict: ok`/`minor-only`
  (keep the PR draft until local rounds are finished).
- Do not apply migrations yourself (do not apply migrations from an open PR).
