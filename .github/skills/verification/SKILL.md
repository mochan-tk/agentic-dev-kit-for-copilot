---
name: verification
description: Prove that work meets its Task issue — layered verification gates, the pre-PR checklist, the acceptance-criteria evidence table, and CI-failure triage. Use this before marking any PR ready for review, when writing the Verification section of a task brief, when a CI check fails, or when reviewing whether someone else's evidence actually proves their claim.
---

# Verification

Agent-produced work is verified in layers, cheapest and most deterministic
first. Each layer exists because the one after it is more expensive: a linter
catches in seconds what a human notices in minutes. The corollary that shapes
this whole repository: **automated checks are the ceiling on agent autonomy** —
work that only a human can verify can never be safely delegated, so investing
in layer 1 is investing in delegation itself.

## Test-first work orders

For executable behavior, acceptance criteria land as **tests before implementation**. The
planner's motto: *slice late, measure early* — rolling-wave keeps task detail
late, but the measuring stick arrives first. A criterion without a command is
an opinion; the wall judges, not the worker's account of the work. Retries
against the wall are budgeted: the same failure three times hands the work up
one tier of the escalation ladder (`session-orchestration` skill) — the ladder
is the cap and the exit, not an invitation to grind until green.

**Bind evidence to the request, including rework.** The implementer records
the latest request/Plan/correction link and the pre-change base/head before
editing. Before claiming completion, inspect the actual relevant diff and
map its changes and assertions to that request. Retain existing green checks
as baseline evidence, not proof of a newly requested implementation. An
unchanged submission, unrelated new SHA, bare test count or text match, or
`task_complete` signal cannot replace the requested delta and its evidence.

For each executable behavior change, add the applicable focused regression
first; capture its genuine failing assertion before the production fix,
commit the test before the fix, and capture fixed success at the identified
revision. Record the command, scalar exit status, relevant assertion output
and actual comparison results separately. For claimed state measurements,
compare named states/paths directly and record the results; word counts or
absent comparisons are not state comparisons. Preserve separately credited
real reds, hashes and test-before-fix order; missing history stays missing,
not reconstructed by rerunning fixed code. Upper tiers inspect this request
binding and these records under the existing layers, rather than rebuilding.

For documentation-only work, show the requested document delta, plus applicable
documentation checks or a before/after procedural walkthrough. Do not invent
source/test edits, red runs or test/fix commits; mixed work still applies the
executable-behavior requirements to its executable changes. This procedure
guides capture and review, not runtime enforcement or proven future compliance.

## The layers

1. **Deterministic** — formatters, linters, type checks, unit/integration
   tests, build. Runs locally and in CI. Binary outcomes only.
2. **Security** — secret scanning, dependency review, code scanning. Never
   ship "temporary" suppressions without a linked issue.
3. **AI review** — three mechanisms, with different jobs:
   - **In-loop critique:** official Rubber Duck, on surfaces where GitHub
     supports it, gives the working agent a contrasting-model opinion on
     plans, designs, implementations, and tests. It is not the final Task
     audit, and unsupported surfaces are never assumed. GitHub currently
     documents it for Copilot CLI and the Copilot app:
     https://docs.github.com/en/copilot/concepts/agents/copilot-cli/rubber-duck
     Follow [Code Review Standards](../../instructions/code-review.instructions.md),
     "Session availability", for actual tool availability and the once-only fallback.
   - **Generic code review:** Copilot code review looks for bugs, security
     vulnerabilities, and logic defects in a diff or PR.
     Since 2026-10-28 (GA), Copilot can also submit an `APPROVED` review
     that counts toward required approvals, but only where admins turn
     approvals on in Copilot code review settings at the enterprise,
     organization, or repository level. That setting is off by default, is
     not API-exposed, and is neither configured nor read by
     `setup-ruleset.sh` or `governance-status.sh`. Kit policy: Copilot
     findings and approvals stay advisory in this workflow and never
     replace deterministic CI checks or human acceptance.
   - **Task-contract audit:** the custom `reviewer` checks Task linkage,
     acceptance evidence, CI/check integrity, File ownership, silent
     deviations, and protected-governance changes. It is required for
     `risk:high` and governance-surface Tasks, and optional otherwise
     (`task-routing`, Review routing).
4. **Human review** — judgment: is this the *right* change?
   Branch rulesets require a PR and the required checks; the required
   approving-review count depends on the `setup-ruleset.sh` profile
   (`solo` and `team`: one; `single-maintainer`: zero). In every profile,
   human acceptance and merge authority still govern (see Approval terms).

**Approval terms.** Keep these four apart in reviews and records:

- **Review approval:** a GitHub PR review in `APPROVED` state, by a human
  or, where Copilot code review settings allow it, by Copilot. It can
  count toward a ruleset's required approving reviews. An "Approval
  recommended" assessment on a `COMMENTED` review is not a review approval.
- **Workflow-run approval:** authorizing a GitHub Actions run held at
  `action_required`. It lets checks run; it approves no change.
- **Acceptance:** the kit-policy judgment by a human reviewer or owner that
  the Task's objective, evidence, and scope are met. No AI review or
  approval supplies it, and a profile that requires zero approvals still
  requires it.
- **Merge authority:** the human owner's or maintainer's decision to merge
  into the protected branch once the ruleset's requirements are met and
  acceptance is recorded. That human, or an agent acting on their recorded
  authorization, may execute the merge. Whether a governance profile lets
  a Copilot approval satisfy merge requirements is a separate decision
  that this skill does not make.

Never compensate for a lower layer at a higher one ("reviewer will catch it")
and never weaken a lower layer to pass ("delete the flaky test"). A failing
gate is information; removing the gate destroys the information.

**The layers run once, not once per session tier.** Layer 1 runs twice by
design — the implementer runs it, then CI runs it — and CI's run is the
authoritative one, which every session above reads through `gh pr checks`. So
a supervising session verifies the **record**: the evidence table, the CI
verdict, the diff against the ownership paths. It does not rebuild the
artifact. Re-run a command only to resolve something specific — records that
contradict each other or CI, evidence that is absent, a claim implausible on
its face — and say which contradiction you were resolving. This sharpens
verify-before-done rather than relaxing it: every ground truth `AGENTS.md` §3
names (`git status`, `gh issue view`, `gh pr view`, `gh pr checks`) is a read
of the record, not a build. Reading the record *is* the check, never a way
around it — an absent or hand-waved evidence table still goes back to the
child with one instruction: record first.

## Copilot code review evidence (optional)

Requesting Copilot code review is optional layer 3 input, used only where it
is enabled and the requester is authorized to spend review quota, because a
manual request bills the requesting GitHub user
(https://docs.github.com/en/copilot/how-tos/copilot-on-github/use-copilot-agents/copilot-code-review).
`.github/scripts/copilot-review.sh` never enables automatic reviews, changes
settings or rulesets, approves, or merges.

1. Observe current state (GET-only):
   `bash .github/scripts/copilot-review.sh status --pr <n> [-R <owner/repo>]`
2. Preview a request without sending a POST (GET-only by default):
   `bash .github/scripts/copilot-review.sh request --pr <n> [-R <owner/repo>] [--effort <lite|balanced|max|adaptive>]`
3. Send one request only under explicit authorization and never retry it:
   add `--execute` (`POST /repos/{owner}/{repo}/pulls/{pull_number}/copilot-code-review`,
   https://docs.github.com/en/rest/pulls/copilot-code-review), then observe
   again with `status`. A pending request answers HTTP `409`; requesting on a
   head that already has a completed review asks for another review and can be
   billed again.

| Command | `state` | Exit | Meaning |
|---|---|---|---|
| `status` | `completed` | `0` | Counted Copilot review covers current `head_sha` |
| `status` | `requested` | `1` | Copilot review is pending in `requested_reviewers` |
| `status` | `stale` | `1` | Counted Copilot reviews exist only for older commits |
| `status` | `not-requested` | `1` | Neither a counted review nor a pending request exists |
| `request --execute` | `requested` | `0` | Request accepted (`201`) or already pending (`409`) |
| `request --execute` | `unavailable` | `1` | Non-2xx refusal (`http_status` and `reason` emitted) |

Exit `2` is a usage or dependency error; exit `3` is uncheckable (read error,
malformed payload, head race, repository mismatch, reviewer identity
disagreement, or unknown POST outcome) and is never a pass.

- **PR evidence fields:** record the `key=value` lines naming `head_sha`,
  `effort_requested` (`default` when `--effort` was omitted; `unknown` when
  the request was not made through the helper), `effort_observed`
  (`unobserved` when absent; it can differ from the requested effort), the
  observed `state`, `review_state` verbatim, and for `unavailable` also
  `http_status` and `reason`. Record the `key=value` lines, not review prose
  ("Reference, don't paste").
- **Head binding:** only `completed` for the current `head_sha` says that a
  Copilot review exists for this head. A `stale` review covers an older commit
  and never counts for the current head; a new push makes an earlier review
  `stale`. After a re-request on an already reviewed head, `completed` can
  still describe the earlier review, so it is not proof that the new request
  finished or which effort it used.
- **Provider distinction:** only a PR review object with
  `is_copilot_code_review` true and author
  `copilot-pull-request-reviewer[bot]` counts. Codex or other bot comments and
  reviews, and human reviews, are other providers and are never recorded as
  Copilot code review; a disagreement between those identity fields is
  uncheckable (exit `3`).
- **Advisory policy:** Copilot findings and `review_state` stay advisory.
  `APPROVED` is at most a review approval under `Approval terms` above, never
  acceptance or merge authority, and no state here replaces deterministic CI
  or human acceptance.

## Pre-PR checklist (implementer)

1. Run every command in the Task issue's **Verification** section; capture
   real output and apply the request-bound evidence procedure above.
2. `git status --short` clean; diff confined to the issue's File-ownership
   paths.
3. New logic has tests at the appropriate level (firmware logic: `native`
   env — see `firmware.instructions.md`).
4. Fill the PR template's evidence table — every acceptance criterion gets a
   row:

```markdown
| Criterion | Evidence (command / link) | Result |
|---|---|---|
| REQ-012: pairing completes < 5 s | `npm test -- pairing.spec` -> 8 passed | pass |
| Docs updated | .github/docs/agreements/requirements.md diff in this PR | pass |
| HIL verified on device | n/a in this task -> follow-up #<n> (exec:ide) | deferred |
```

`deferred` is legal only when a follow-up issue exists and is linked, and it
blocks `Outcome: completed` until the requester revises the work order
(session-orchestration skill, Outcome notes); "pass (untested)" is not a
result.

**Reference, don't paste.** Evidence sometimes involves real data. PII,
credentials, and customer records never land in issues, PRs, or commit
messages — they live in access-controlled storage and the ledger links to
them. A redacted excerpt plus a link beats a raw paste; a leaked ledger
cannot be unleaked.

## Four-quadrant diagnosis

Every task leaves four artifacts on the ledger: the **work order** (issue
body), the **plan comment** (issue timeline), the **diff** (PR), and the
**evidence & checks** (evidence table + CI). When an outcome is wrong, locate
the failure before fixing anything — each quadrant has a different owner and
a different address:

| Wrong artifact | Question | Address |
|---|---|---|
| Work order | Was the wrong thing ordered? | Requester fixes the issue body + change comment; replan downstream (`plan-management`) |
| Plan comment | Right order, wrong approach? | Post a revised-plan comment — the comment sequence is the plan's history |
| Diff | Right approach, wrong execution? | Fix the code; ordinary rework inside the task |
| Evidence & checks | Wrong thing passed the wall? | Strengthen the checks (a test gap is a retro candidate); never weaken them |

CI-failure triage (below) is the entry point for the evidence quadrant.

## CI failure triage

When a check fails, classify before touching anything:

- **Environment** (missing tool, network, flake): fix the environment —
  usually `.github/workflows/copilot-setup-steps.yml` or CI config — and note
  it as a retro candidate.
- **Defect** (the code is wrong): fix the code.
- **Specification mismatch** (the test encodes a requirement the task was
  told to change, or the requirement itself is wrong): **stop patching.**
  Apply `needs:replan`, record the mismatch on the issue, and let the plan —
  or the agreement — be corrected first. Making a wrong test pass is the most
  damaging "fix" an agent can make.

## Writing good Verification sections (planner)

- Commands must run in the task's routed environment (`exec:cloud` tasks get
  no hardware — split HIL criteria into an `exec:ide` follow-up).
- Prefer commands over prose: "run X, expect Y" beats "make sure it works".
- Include the negative case when it matters ("`grep -R <secret-pattern>`
  returns nothing").
