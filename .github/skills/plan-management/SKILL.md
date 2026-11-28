---
name: plan-management
description: Build and maintain the executable plan as a GitHub issue graph — Epics, just-in-time Task decomposition, blocked-by dependencies, the actionable frontier, and replanning after deviations. Use this whenever creating or splitting issues, deciding what can run in parallel, wiring or changing dependencies, reacting to a task outcome that invalidates later tasks, or asking "what should agents work on next".
---

# Plan Management

The plan is not a document; it is the issue graph itself. Epics hold the
outline, Task issues hold executable work orders, `blocked-by` edges hold the
ordering, and the graph's edit history is the plan's change log. A schedule
drawn once never survives contact with reality — so this skill optimizes for
cheap, auditable plan *changes*, not for a perfect initial plan.

Requires GitHub CLI **v2.94.0 or later** (native `--parent`, `--blocked-by`,
`--blocking` support). Check with `gh --version`.

## Data model

| Concept | GitHub primitive | Conventions |
|---|---|---|
| Outline item / phase | Epic issue | label `type:epic`; template `epic.yml`; holds outcome, scope, phase outline |
| Work order | Task issue, sub-issue of an Epic | label `type:task`; template `ai-task.yml`; one `exec:*` label |
| Ordering constraint | Issue dependency (`blocked by` / `blocking`) | the only mechanism for sequencing — never encode order in prose only |
| Ready gate | label `ai:ready` | present only when the brief is complete enough for a context-free agent |
| Plan exceptions | labels `needs:replan`, `needs:human` | set by executors; consumed by planner/orchestrator |
| Risk gate | label `risk:high` | exception only: the task pauses after its plan comment until approved (see Intervening, and `session-orchestration`) |
| Portfolio view | GitHub Project (optional) | group by Epic, surface `Blocked` markers; keep Project fields derived from issues, not the reverse |

**Tracking-graph rule.** Diagnosis walks exactly four edge types: Epic →
sub-issue, `blocked-by`, in-body `#N` citations, and PR `Closes #N`. The one
writing rule that keeps the graph walkable: **an issue derived from another
(follow-up, discovered defect, split) cites its origin as `#N` in one line
of its body** — the `Derived from:` line in the task template exists for
this.

## Rolling-wave decomposition

0. **Own the roadmap decision here, before the first decomposition.** Look for
   `<repo> roadmap` with `gh project list --owner <owner>`. If it is absent
   and no Epic carries a comment beginning `Roadmap board: declined`, ask one
   consent question; on yes run `.github/scripts/setup-project.sh init`, on no
   post that exact marker on the current Epic and continue. The marker is a
   repository-wide decision: later decompositions search all `type:epic`
   issues (open and closed), so a human is not asked again after the first
   decline. A declined or unavailable board never blocks decomposition. Once
   the board exists, backfill every open `type:epic` issue returned by
   `gh issue list --label type:epic --state open` with `setup-project.sh add`;
   onboarding created those sibling Epics before this first decomposition, so
   waiting for future creation would leave them invisible again.
1. Create Epics for the whole outline up front -- cheap, low detail, gives the
   "what comes next" visibility agents need for preparation. One Epic per
   phase, all siblings: the graph is two levels, so an Epic is never a
   sub-issue of another Epic. Order them with `blocked-by`. When the roadmap
   exists, place every Epic without approved dates on the board with
   `.github/scripts/setup-project.sh add --project <number> --issue <n>` --
   board visibility never waits for dates, while future-phase Epics without a
   meaningful span yet stay undated (`no dates: <reason>`) rather than
   receiving silent defaults.
2. Decompose an Epic into Task sub-issues only when its phase is about to
   start (or when the frontier is nearly empty). Detail decays; write it late.
3. Every Task must clear the planner quality bar
   (self-contained, checkable, bounded, partitioned, routed —
   see `.github/agents/planner.agent.md`). Only then add `ai:ready`.
   Roughly 400 changed lines is a planning guideline, not an acceptance
   criterion: consider splitting by semantic independence, authority,
   review difficulty, and the tests/generated ratio, not mechanical slicing.
   Include related tests and configuration in File ownership from the
   initial Task; workers never widen declared ownership.
   Criteria that can only be met after the merge (a tag, a release, a
   deploy check) must say so in the work order — they commit the PR to
   `Refs #<n>` and a manual close (AGENTS.md §4). When the roadmap exists,
   every created Task goes on the board: via `setup-project.sh dates` when
   the owner approved its proposed span, or `setup-project.sh add` when its
   dates were declined or marked `no dates: <reason>` -- visibility never
   waits for approved dates.
4. Partition for parallelism: tasks meant to run concurrently must have
   disjoint **File ownership** path sets. If two tasks need the same paths,
   add a `blocked-by` edge between them — serialization by dependency beats
   merge-conflict roulette. Dependencies represent real ordering constraints
   only, not invented stage gates.
5. Once the round's Task issues exist, correct the Epic body's state line:
   replace the onboarding draft marker (*"Draft from onboarding — … nothing
   is decomposed until you approve."*) with one line naming the phase just
   decomposed and the date. Epics without that marker simply gain the line.
   Rewrite the same line on every later round — an Epic is decomposed many
   times, so a one-shot "approved" claim would go stale immediately. This
   is the one issue body an executing session may edit: AGENTS.md §5 binds
   an agent to its own **Task** issue, and the Epic is the plan it works
   from, not the work order it executes.
6. Propose `Start date` and `Target date` spans for the round's Epic and
   Tasks with a stated one-line basis (for example dependency order, sizing,
   and today's date), or an explicit `no dates: <reason>`. After the owner
   approves, edits, or declines the proposal, write approved spans with
   `.github/scripts/setup-project.sh dates` and place any remaining unscheduled
   items with `setup-project.sh add`, then record the approved schedule or
   the owner's decline on the Epic. Dates are estimates, not commitments;
   replanning re-proposes moved spans for approval, and silent defaults stay
   forbidden.

## The frontier

**Frontier = open Task issues labeled `ai:ready` whose `blocked by` issues are
all closed.** This is a discovery result, not a complete claim, ownership,
or authorization decision. Recheck selected work against the current ledger
before dispatch.

- Compute it with `.github/skills/plan-management/scripts/frontier.sh`, or manually per issue:
  `gh issue view <n>` shows `Blocked by:` rows; each listed issue must be
  CLOSED. (Dependency data is also exposed as JSON fields in gh ≥ 2.94 — run
  `gh issue view <n> --json` with no field list to see the exact field names
  your version supports.)
- Before dispatching two frontier tasks together, re-check ownership
  disjointness — the graph guarantees ordering, not file safety.
- The script requires `jq` and fails nonzero without publishing partial rows
  when candidate, dependency, completeness, identity, or state reads are
  unknown. It accepts complete `blockedBy.nodes`/`totalCount` JSON. The public
  [gh v2.98.0 exporter](https://github.com/cli/cli/blob/v2.98.0/api/export_pr.go#L84-L98)
  emits node `id`, `number`, `title`, `url`, `state`, **not `repository`**.
  Derive identity only from canonical `https://github.com/OWNER/REPO/issues/N`
  URLs whose issue number matches the node. Other hosts (including Enterprise),
  schemes, ports, userinfo, query/fragment suffixes, encoded paths, and dot
  segments are unsupported and fail closed, not mapped to the current repo.
  Exported state never replaces the unique-blocker state read. Keep fixtures
  faithful to the public exporter, not augmented internal GraphQL types.
  A failed JSON query may use an explicit validated legacy
  `Blocked by:`/`blocked-by:` metadata row; missing, malformed, or potentially
  truncated legacy data (50 references) fails closed. Retry discovery with
  a supported CLI rather than treating those errors as no work.
- Shared blocker states are read once per repository/issue in an invocation,
  including cross-repository dependencies. Nothing is cached on disk or
  between invocations. Known OPEN blockers do not suppress later read errors.
  Candidate discovery retains the existing 200-issue limit; it is not a
  claim that every eligible issue in a larger repository was enumerated.

## Epic closeout & plan-health check

"All sub-issues closed" is not a close rule: an Epic also carries success
criteria and deferred items that need an explicit decision. Closing an Epic
is therefore a recorded decision, and a read-only check finds the Epics
where that decision is still owed.

**Closeout record.** The responsible Epic orchestrator session or the human
owner posts an Epic comment whose first line is `## Epic closeout: <summary>`
(no leading blank line or greeting). Its body gives a disposition for every
unchecked `Success criteria` and `Deferred from onboarding` item -- met,
waived with a reason, moved to a named follow-up issue, or still pending --
names any sub-issue that was not closed as completed, and states the
decision: close now, or keep open and why. Nothing closes an Epic
automatically, and closure authority is unchanged: the orchestrator role
still hands closing an Epic early to a human, which includes closing it
with items waived or still pending.

**Freshness.** Epics are decomposed in rolling waves, so a record counts
only when its `created_at` is at or after the latest sub-issue `closed_at`.
After a later wave the earlier record is stale: post a new record, never
edit the old one.

**The check.** Run
`.github/skills/plan-management/scripts/plan-health.sh [-R owner/repo]`.
It is GET-only and reports each open `type:epic` issue that has at least
one sub-issue, has every sub-issue closed, and lacks a fresh closeout
record. Unchecked items are listed as *disposition required*, not as unmet,
and sub-issues not closed as completed are surfaced for review. It checks
sub-issue state; pull-request merge state is not queried separately. Epics
with no sub-issues or with open sub-issues are never flagged.

| Exit | Meaning |
|---|---|
| 0 | no open Epic is flagged |
| 1 | at least one open Epic is wrap-up eligible without a fresh closeout record |
| 2 | usage error or missing dependency |
| 3 | uncheckable: an unreadable, incomplete, or malformed API read; stdout is empty |

Treat 2 and 3 as no verdict, never as healthy. Orchestrators run the check
in the Sync step and before reporting a phase done, then route each flagged
Epic, with its listed items, to its Epic session or the human owner. Output
is safe to paste: the script's own words keep `#<n>` ahead of state words,
and a closing keyword directly before an issue reference inside echoed item
text is displayed with `[no-auto-close]` in between.

## Command cookbook

Body files start from the canonical templates bundled with this skill:
`templates/epic-body.md` and `templates/task-body.md` (issue forms in
`.github/ISSUE_TEMPLATE/` mirror the same sections but apply only to the
web UI).

```bash
# Create an Epic (body: copy of templates/epic-body.md, filled in)
gh issue create --title "Epic: <outcome>" --label "type:epic" --body-file epic-body.md

# Create a Task under Epic #12, blocked by #14 and #15 — one call wires
# parent, labels, and dependencies atomically
# (.github/skills/plan-management/scripts/new-task.sh wraps this call; body:
#  copy of templates/task-body.md, filled in)
gh issue create --title "<task title>" --label "type:task,exec:cloud,ai:ready" \
  --body-file task-body.md --parent 12 --blocked-by 14,15

# Re-wire ordering on an EXISTING issue (only here does edit stay in play)
gh issue edit 23 --add-blocked-by 22
gh issue edit 23 --remove-blocked-by 14

# Inspect structure
gh issue view 23            # shows parent, Blocked by:, Blocking: rows
gh issue list --label "ai:ready" --state open --json number,title,labels
```

## Roadmap scheduling

Optional: visualize Epics and Tasks as spans on a Projects v2 roadmap. The
board stays a *view* of the issue graph — fields are derived from issues,
never the reverse (see the Portfolio view row in the Data model). Rolling-wave
steps 0, 1, and 6 own *when* the board is offered, populated, and scheduled;
this section owns only *how* those commands work.

Bootstrap the board once per repository (idempotent: reuses the same-title
project, skips existing fields, re-links safely). `init` creates the DATE
fields `Start date` / `Target date` plus a single-select field `Kind`
(options `Epic`, `Task`) so both issue kinds are distinguishable on the
board:

```bash
.github/scripts/setup-project.sh init      # creates "<repo> roadmap", owner = repo owner
```

Put an Epic or Task on the board when it has no approved schedule yet, or
when the owner declined dates or marked it `no dates: <reason>` (idempotent:
reuses the existing item without changing schedule dates, sets `Kind` from
the issue's canonical label, and prints a one-line schedule reminder):

```bash
.github/scripts/setup-project.sh add --project <number> --issue <n>
```

Projects v2 boards cannot be repo-owned -- they always belong to a user or
org, so the board URL is `github.com/orgs/<owner>/projects/<n>` (or
`/users/...`). That is normal. `init` links the board to the repository,
which makes it appear in the repo's **Projects** tab
(`https://github.com/<owner>/<repo>/projects`) -- look for it there. Pass
`--owner <login>` only to place the board under a different user/org.

When the board exists, propose `Start date` and `Target date` spans with a
stated basis (for example dependency order, sizing, and today's date), wait
for the owner to approve, edit, or decline, and write approved spans with
`dates` (never silent defaults). Dates remain estimates; when replanning
moves a schedule, re-propose the moved spans for owner approval and re-run
`dates` to replace both dates on the existing item. One `dates` call adds or
reuses the item, writes both date fields, and sets `Kind` from the issue's
labels (`type:epic` -> Epic, `type:task` -> Task):

```bash
.github/scripts/setup-project.sh dates --project <number> \
  --issue <n> --start 2026-07-07 --target 2026-07-11
```

### Catching up an existing board

When an existing roadmap board already holds undated issues, backfill its
schedule through the same proposal gate rather than bulk or automatic writes:

1. List issues of the target repository on the board that lack `Start date`
   or `Target date` (read-only; cross-repository and UI draft items are
   counted separately and skipped):
   ```bash
   .github/scripts/setup-project.sh undated --project <number>
   ```
2. Propose `Start date`, `Target date`, and a one-line basis (or
   `no dates: <reason>`) for each listed issue, and wait for the owner to
   approve, edit, or decline.
3. Run `setup-project.sh dates` only for the issues whose spans the owner
   approved; leave declined or `no dates` items untouched.
4. Record the approved catch-up schedule (or the owner's decline) in an
   issue comment on the relevant Epic (or tracking issue).

**One-time manual steps:** in the project UI, add a *Roadmap* view, pick
`Start date` / `Target date` as its date fields, and set **Group by** to
`Kind` so Epics and Tasks render as separate swimlanes. View creation and
configuration (including Group by) are not exposed by the GitHub API, so
`init` cannot script this part; it reminds you on every run.

## Intervening in a task (three doors)

A posted plan is actionable immediately — plans do **not** require
pre-approval (lazy consensus); intervention is the exception, and it takes
exactly one of three doors:

1. **Steer the approach** (order unchanged): comment on the Task issue; the
   executor posts a *revised-plan comment* — conclusions only, never editing
   the old one. The comment sequence is the plan's history
   (`session-orchestration` skill).
2. **Change the order** (scope/criteria changed): edit the issue body — it is
   the requester-owned work order — and post the change comment immediately
   (Replanning §3). Pull `ai:ready` while the brief is stale.
3. **New work discovered**: never bolt it onto the in-flight task — file a
   new issue citing its origin `#N` in one line (tracking-graph rule) and
   wire `blocked-by` as needed.

Exception gate: a task labeled `risk:high` pauses after its plan comment
until an approval comment lands (`session-orchestration`, Risk gate). All
other tasks pass through (lazy consensus). Planner/requester guidance:
approval names permitted scope, execution authority, and risk once. Within
that scope, test -> red -> implement -> green proceeds without further
approvals. Re-approval is required only for material changes to production
impact, authority, ownership, or acceptance criteria, not stage transitions.
Keep the explicit exception: owner-typed GO immediately before an
irreversible live write. Human merge authority remains unchanged.
Reversible implementation-internal choices that preserve acceptance criteria
do not return to the human; this does not waive the material-change triggers
above or let workers widen declared ownership.

## Replanning procedure

Trigger: a Task closes with recorded deviations; a `needs:replan` label
appears; an Epic's assumptions are invalidated; or the frontier is empty while
the Epic is unfinished.

1. Read the triggering record (issue comment / PR "Deviations" section). The
   trigger must already be written down — if someone asks you to replan from a
   verbal report, record it on the issue first (persistence rule, `AGENTS.md`).
2. Walk the downstream graph: the trigger issue's `Blocking:` list, its Epic's
   remaining sub-issues, and any task whose File ownership or references
   mention the changed area.
3. For each affected issue decide: **keep / modify / split / add / close**.
   Apply the decisions with `gh issue edit` / `create` / `close` — edit the
   graph, don't just talk about it. Closed-as-obsolete issues get a one-line
   reason; never delete issues (history is the audit trail). Every edit to a
   Task issue's **body** gets an immediate change comment on that issue:
   what changed, why, and whether in-flight work must replan. GitHub keeps
   body edit history behind the *edited* dropdown, but it never appears in
   the timeline — the change comment is what keeps the diagnosis trail
   readable top to bottom.
4. Remove `ai:ready` from any task whose brief is no longer accurate; restore
   it only after the brief is fixed.
5. Post one rationale comment on the Epic: what changed, why, and the list of
   added/modified/closed issue numbers. This comment stream is the diff log of
   the schedule.
6. Clear the `needs:replan` label from the trigger issue.

## Anti-patterns

- **Giant tasks** ("implement the whole feature") — undispatchable and
  unreviewable; split until each task fits one session/PR.
- **Hidden ordering** in prose ("do this after the API lands") without a
  `blocked-by` edge — invisible to frontier computation, so it *will* be
  violated by a parallel dispatch.
- **Silent work-order edits** — changing a Task issue's body without the
  change comment above. The timeline no longer explains what the executing
  agent saw at each point, so deviations stop being diagnosable.
- **Plan-in-a-file drift** — maintaining the real plan in a `plan.md` while
  issues rot. Session-local plan files are caches (see
  `session-orchestration`); the graph is the truth.
- **Premature detail** — fully decomposing phase 4 while phase 1 is running;
  you will rewrite it, and stale `ai:ready` tasks are dispatch hazards.
