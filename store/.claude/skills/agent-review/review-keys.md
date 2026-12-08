# Review finding keys

Every finding in `[REVIEW RESULT]` starts with `[<category>/<key>]`. By the key
`/pr-review-retro` (`mine_review_results.py`) groups repeats across PRs — a key invented
anew for the same mistake hides the repeat.

Rules:
- Look for a fitting key here first. A new one only if none describes the mistake;
  then add a line to this file in the same review.
- A key is kebab-case, about the **type of mistake**, not the place: `check-then-write`,
  not `order-status-field`.
- The category is one of five: `correctness`, `simplification`, `efficiency`,
  `security`, `style`. No other categories: `docs/`, `tests/`, `pr/` split one mistake
  into many groups. Use the canonical key, not a synonym:
  PR body (`pr-body-mismatch`, `pr-body-claim`, `body-mismatch`) → `style/pr-body-inaccurate`;
  stale comment or doc next to the change → `style/stale-comment`;
  missing test (`coverage-gap`, `missing-case`) → `correctness/test-gap`;
  `mirror-implementation` → `correctness/test-mirrors-impl`.
  `mine_review_results.py` maps these synonyms too, but only the known ones.
- If nothing fits and the finding is one-off — `<category>/other`.

## correctness

- `null-guard` — dereferencing something that may be null/undefined.
- `missing-field-default` — optional API field absent; a default (0/false/[]) opens a path that would be blocked if the field were present.
- `check-then-write` — the check and the write are separate queries, state changes between them.
- `async-ordering` — synchronous accounting/side effect sits behind an `await` or before success is confirmed; stale response without a guard. (Two DB writes with a check between them are `check-then-write`.)
- `silent-failure-swallowed` — an error or partial failure is swallowed: catch without log/throw, allSettled result discarded.
- `missing-error-handling` — a new external call (other DB, HTTP) in a check path is not wrapped, while its sibling call sites catch it: an outage turns an expected 4xx into a 500.
- `new-external-dependency` — a refactor makes an existing read path call an external service it did not need before (e.g. a shared hydrate now calls another service); callers that only use other fields gain a new failure mode or silent fallback.
- `fail-open-too-narrow` — a fail-open branch catches only one error class, so another failure of the same call (bad payload, TypeError) still turns a committed write into a 5xx.
- `error-lacks-context` — a thrown error/log names a count or a generic failure but not the item that failed (missing key, id), so the operator must reproduce it to find out.
- `nullable-sql-filter` — `!= X` / `= X` on a nullable column silently drops NULL.
- `float-money-rounding` — money in float without rounding to the cent, comparisons and caps drift.
- `accepted-field-ignored` — a request field passes the schema and the endpoint answers 2xx, but the value is never applied (not priced, not stored, not paid): the user believes it took effect.
- `write-ignores-current-state` — a state-transition write (reopen, close) has no WHERE on the current state: called on a row already in the target state, its side effects (clock reset, timestamps, events) still apply.
- `committed-artifact` — something extraneous got into the commit: a node_modules symlink, test-run logs.
- `migration-assumes-state` — a migration relies on an id/constraint/existence without checking, destructive without a guard.
- `migration-not-idempotent` — a migration is not safe to run twice. Idempotency is required and must be checked: a rerun on a database that already has the change must be a no-op (guard existing columns, indexes, and rows; do not drop or rewrite without a current-state check).
- `outbound-no-timeout` — fetch/axios/HTTP client without timeout or AbortSignal.
- `sibling-branch-missed` — fix in one branch/copy, the adjacent one with the same pattern left.
- `silent-value-coercion` — a form helper rewrites a stored or typed value to a different one (truncate, clamp, default) on save without telling the user, where before the save rejected it.
- `test-mirrors-impl` — the test checks SQL substrings/a mock chain instead of behavior.
- `test-gap` — changed behavior or a branch is not covered by a test.
- `zero-sentinel` — stores/returns 0 where NULL means "unknown", and 0 overrides the fallback in COALESCE.
- `test-silent-skip` — a test exits via `return`/warn when a precondition (table, env) is missing and counts as green; never executes in CI.
- `test-missing-precondition` — a test never sets up what the code under test requires (role on a stubbed `Permissions.user`, feature flag, provider), so the component renders nothing: positive cases fail and "renders nothing" cases pass vacuously.
- `test-state-leak` — a test replaces shared state (config property, global) and restores it only on the happy path, after an `await`; a failure leaks the value into later tests.
- `test-order-dependent` — a test passes only after earlier tests in the file left rows/state behind; run alone (`-t`) it fails or proves nothing.
- `test-ambiguous-query` — a single-match query (`getByText`, `getByRole`) hits several elements (same text in sibling cells or rows), so it throws "Found multiple elements" and the test fails for a reason unrelated to the behavior.
- `test-vacuous-assertion` — a negative assertion (`.not.toBe(x)`, `not.toContain`) on a value that may be missing (`arr[0]?.field`) passes when the code produces nothing at all.
- `test-red-missing` — a test listed as "tests first" already passes on the base branch (an earlier branch decides the result), so it guards but does not prove the fix.
- `test-stale-expectation` — an existing test asserts the exact old payload/output (`toHaveBeenCalledWith(url, body)`) that the change alters, and the PR leaves it unchanged: the suite goes red.
- `safety-guard-narrowed` — a conservative exclusion (an evidence gap, a fail-closed check) is narrowed to a subset of the cases it covered, and one dropped case still has the risk the guard existed for.
- `scope-cut` — scope cut relative to the plan's `## Task spec`.
- `access-rule-drift` — a migration/backfill derives grants with a rule that differs from the check it replaces (SQL `LIKE 'ns.%'` vs a client check over a fixed key list): access silently widens or narrows when data changes.
- `resource-leak` — object URLs, timers, subscriptions, connections are not released.
- `cancel-after-release` — a cancel/kill aimed at a pooled connection (`KILL QUERY <threadId>`) can run after the connection went back to the pool and hit another request's statement.
- `wrong-aggregation-weight` — an average/share is rolled up across periods with the weight of the wrong population (fired instead of resolved, etc.), the total is skewed.
- `client-server-limit-mismatch` — a limit/cap exists on the backend but not on the frontend (or vice versa): the user gets a 400 instead of an inline hint.
- `input-validation-gap` — input passes the schema but is invalid semantically (a nonexistent date, etc.) and causes a 500 instead of a 400.
- `sql-alias-not-joined` — an expression in WHERE/ORDER BY/SELECT references an alias that a conditional JOIN does not add for some inputs: `Unknown column` → 500.
- `unknown-column-name` — a query selects a column that does not exist in the table (name guessed, not read from schema or a sibling repository); DB-mocked unit tests stay green, the real query fails: `Unknown column` → 500.
- `index-hint-unknown-index` — a `FORCE/USE/IGNORE INDEX` hint names an index that exists only on prod (not in the repo schema / migrations): MySQL raises error 1176 `Key ... doesn't exist` on every other env → 500. Optimizer hints (`/*+ NO_INDEX(...) */`) only warn.
- `write-to-unread-store` — data is written to a table or collection the runtime does not read (a legacy copy): the feature silently does not work.
- `closed-enum-response-schema` — the response schema has a closed union of literals for a value coming from a adjacent service: a new upstream value breaks fast-json-stringify serialization → 500 for the whole response.
- `amount-components-mismatch` — the total and its components are written inconsistently (total omits a retained part, remainder left on a full reversal).
- `upstream-contract-mismatch` — a call to a adjacent service diverges from its real contract (HTTP method/route, where auth/secret lives, response nesting), while the test mocks the shape the implementation expects.
- `schema-default-injected` — a `default` in the request schema (including one inherited via `Type.Partial`) is filled in by Ajv into a missing field: PATCH/guard see a "sent" value the client never sent.
- `non-idempotent-event-apply` — a delta (counter ±1, list push) is applied both by the local action and by the server's echo event for the same id, or by a repeated event: the state drifts twice.
- `idempotency-key-reuse` — an idempotency key built from state that can return to an earlier value (a balance, a remainder), so a later different request repeats an old key and the provider silently returns the old result; build it from a monotonic value (refunded total, row count).
- `text-match-false-positive` — a guard/hook matches a command by regex over text: fires on a mention in quotes/a commit message/a heredoc, while an equivalent form (options, `cd`, relative `-C`) slips past.
- `non-atomic-multi-write` — several dependent writes (row + flag, etc.) without a transaction or compensation: a failure in the middle leaves half the state and a retry duplicates the first write.
- `presence-stale-target` — recipients are picked by a stored online flag/socket id that one tab's disconnect clears while another tab of the same user stays connected: the live user gets nothing.
- `ui-regression-on-swap` — a component/tag swap (raw HTML → library component, table → div grid) changes layout or behavior the old markup gave for free: Stack default direction row, sticky header bound to its row, always-rendered header now conditional.
- `stale-unsaved-after-unmount` — FormSection / unsaved-changes store keeps `isUnsaved: true` after the form unmounts (tab switch, conditional render); close-confirm fires when nothing is in edit mode.
- `refactor-not-equivalent` — a batch/perf rewrite that must keep output identical diverges for a legal input the old path passed through (NULL column replaced by a `??` fallback, empty set, missing row).
- `null-overwrite-existing` — an upsert assigns the fresh value directly, so an empty or failed parse overwrites a stored non-null value (or a placeholder overwrites a real type).
- `expected-miss-counted-as-failure` — a normal "not found" (404) is counted as a failure by a breaker/backoff and shuts a source down for the run.
- `transient-cached-as-permanent` — a skip/backoff cache meant for permanent errors (404) also stores transient ones (5xx, 429, gateway errors), so a short outage parks every target for the whole TTL.
- `timestamp-not-bumped` — a "retry/refresh after N days" rule keys on `updatedAt`, but the save skips the UPDATE when values are unchanged (TypeORM), so the row is re-selected forever.
- `probe-narrower-than-use` — a readiness/feature probe checks less than the code path then needs (one table of five, no grant check) and caches success: a partial setup passes the probe, then every real call fails with no fallback.
- `clear-replaced-by-live-guard` — a one-shot clear of stored state (null a column, delete a row) is replaced by a live condition in the read (`NOT EXISTS <flag>`): when the condition ends, the old state is read again, while the clear would have kept it gone.
- `row-state-index-keyed` — per-row UI state (open modal/popover, draft text) lives in a cell of a table without `rowKey`; a live list shift re-targets the open UI to a different row, or recycles and drops it.
- `cache-bypassed-by-local-state` — a cache with TTL/invalidation is added, but the consumer keeps its own copy (component state, module var) for longer and never re-reads the cache, so the invalidation has no visible effect.
- `target-set-too-broad` — a destructive or side-effect action (close, delete, notify) selects its targets by a condition wider than the intent ("anyone not accepted" instead of "the one who cancelled"), so it hits rows the task never meant.
- `guard-wider-than-case` — a fix adds a skip or ignore guard for one kind of input but keys it on a wider condition that also matches another kind, so valid updates of the second kind are dropped.
- `duplicate-spoken-name` — a user-facing list (spoken/printed) is built per item without dedupe, so one name repeats ("PM, PM").
- `thenable-return-lost` — an awaited async helper returns a thenable (Fastify `reply`, a query builder) as its result; `await` adopts its `.then` and yields `undefined`, so a caller's `if (result) return` guard never fires.
- `ambiguous-write-outcome` — a non-idempotent write whose request was sent but whose answer was lost (timeout, body read error, unparseable 2xx) is reported as "unreachable"/"not saved"; the caller (often an LLM agent) retries and the write lands twice.
- `state-transition-side-effects` — a close/remove/release/reassign (or a no-op write) leaves a related row, event, counter or flag out of sync: reopened, orphaned, event skipped, never re-placed.
- `selection-predicate-mismatch` — a read query/filter picks rows by a condition wider or narrower than the intended entity: not scoped to bot/owner/segment, arbitrary `.first()` of a 1:N join, NULL read as a value, LIMIT hides rows. Destructive cases are `target-set-too-broad`.
- `ui-action-state-gap` — a control's enabled/loading/feedback state does not match the real action: no await or toast, the loading key differs from the sent key, a loader stuck after a failed load, a no-op save enabled.
- `stale-sibling-field` — a source value changes, but a field, draft or flag derived from it is not cleared or bumped (a derived distance stays after its source row is removed).
- `partial-revert-breaks-invariant` — a "restore/undo only this part" action (one group, one role) reverts a subset of linked state, so a cross-part rule (read/write pair, page requirement) is left violated.
- `failure-blast-radius` — failure of an optional/enrichment step inside a shared try (or one bad item) fails the whole request, fan-out or startup.
- `async-teardown-race` — a stop/unload call returns before the teardown finishes (launchctl bootout, docker stop, server close), and the next start runs right away, so a restart/re-enable fails and leaves the job off.
- `test-env-diverges-from-prod` — test setup hand-copies or patches prod config/schema, so green does not prove prod behavior.
- `deploy-order-coupling` — the change reads something another PR/service ships (column, endpoint) and breaks if deployed first; or Deploy actions do not say so.
- `payload-type-assumed` — a parser/regex/lookup assumes the JSON type of a stored value (number) while a real writer stores another (string): the feature silently does nothing on real data, and tests with typed fixtures stay green.
- `css-override-loses-cascade` — an override of a component-library rule uses equal specificity, so it depends on stylesheet load order and loses when the library CSS loads later; raise specificity (`.lib-tooltip.my-class`).
- `state-cleared-before-refetch` — an effect clears the drawn/displayed state at the start of a refetch instead of replacing it on the answer: the UI goes blank (map line, list) for the request time on every input change.
- `collation-key-mismatch` — SQL groups/joins by a text key under a `_ci`/`_ai` column collation, while the returned key or the JS twin of the rule compares bytes: one SQL group carries several key strings, or SQL and JS group differently.
- `subquery-scope-mismatch` — a correlated EXISTS / "has a partner" check ignores the outer query's filters (date window, status, scope), so a row passes the 2+ rule while its partner is not in the result.
- `helper-copy-drift` — new code re-implements an existing helper (id spellings, mapping) and diverges from it for a legal input, so the copy matches a different record than the canonical one.

## security

- `leak-internal-errors` — raw text of upstream errors or internal enums goes to the client.
- `authz-missing` — no permission check on the action/data.
- `html-injection` — user-controlled text reaches an HTML sink (`dangerouslySetInnerHTML`, a library prop rendered as HTML, `innerHTML`) without escaping: stored XSS in the viewer's session.
- `pii-to-telemetry` — personal data reaches a third-party sink (Sentry, external logs) through data the SDK attaches on its own: request URL/query string, scope user, breadcrumbs.
- `credential-in-logs` — a short-lived credential (presigned URL, token) reaches device/app logs through a shared body/header logger or a debug `Log.d`.
- `wrong-timestamp-semantics` — a rule keys on a timestamp column that does not mean what the rule needs (`created_at` of an upserted row that is re-activated, not re-created): the window is measured from the first event, not the latest one.
- `config-value-misused` — a config value with one meaning (a default, a UI preset) replaces a constant with another meaning (an external API limit, a hard cap): data is cut or the external call fails for some config values.
- `raw-sql-interpolation` — a value is put into `db.raw`/SQL text by string interpolation instead of a binding; a NaN/string value breaks the query or injects text.

## efficiency

- `unbounded-query` — no LIMIT/ORDER BY/cap on the number of chunks or log size.
- `duplicate-query` — the same table is read twice where one query suffices.
- `serial-timeouts-in-loop` — outbound calls with a per-call timeout run one by one inside a scheduled tick; a hanging upstream stalls the tick for N x timeout.
- `error-report-flood` — a check on the per-request hot path reports every failure (log error + Sentry) with no once-per-outage guard: a dependency outage sends one event per request and burns the Sentry quota.
- `quadratic-lookup` — a per-item `find`/`includes` over the whole list inside a render or loop (n² on a list that can be thousands of rows); build a Map/Set once.
- `migration-online-ddl` — `ADD KEY`/`ADD COLUMN` without explicit `ALGORITHM=INPLACE, LOCK=NONE` / `ALGORITHM=INSTANT`: MySQL may silently fall back to COPY and block writes on a hot table.

## simplification

- `duplicated-logic` — the same block in several places, begs for a helper.
- `dead-code` — after the change a method/branch is no longer called from src (only mocks in tests remain).

## style

- `schema-optional-mismatch` — `Type.Optional` in the schema diverges from the type/runtime.
- `stale-comment` — a comment/doc next to the change no longer matches the code.
- `comment-verbose` — a new comment longer than one line, or one that restates the code/name (project rule: only non-obvious, 1 line).
- `pr-template` — the PR body is not per template, `docs/qa-checklist.md` was touched.
- `pr-body-inaccurate` — the PR body or a QA step describes behavior the code does not have (or no longer has).
- `doc-stale-claim` — a domain note/doc states a rule that the code/migrations have already replaced (rule removed, flag turned off).
- `doc-condition-incomplete` — a domain note/doc describes a condition wider than the code: skipped branches/exceptions where the rule does not fire.
- `ui-layout-nit` — a CSS/layout change looks wrong: wraps, sticky border lost, column width changed without reason, inline style where the repo uses CSS.
- `repo-hygiene` — a repo rule or tool check is broken: missing session log, `git diff --check`, prettier, PR not draft, version-bump collision.
- `ui-copy-misleading` — a UI label/aria reads differently from what the number from the API means (a statistic looks like a live value, a level like a flow).
- `legacy-parity-gap` — a port of a legacy flow writes different rows/columns/defaults or skips a side effect the legacy flow has, without the difference being a recorded decision.
- `project-pattern-drift` — new code puts files/models/layers where the repo does not keep them (wire models outside `data/model`, two interfaces in one file), against an explicit "follow existing patterns" review ask.
- `not-ready-components` — a frontend PR builds UI from raw `<table>`, `<dl>`, `<h1-4>`, `<ul>`, `<button>` or a new `.css` where a ready component exists in the project's component library (see the frontend `CLAUDE.md` section on reusing ready components).
