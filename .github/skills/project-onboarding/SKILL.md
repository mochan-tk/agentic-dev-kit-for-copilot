---
name: project-onboarding
description: Tune this generic scaffold to a concrete target project — inventory the repo, interview only the gaps, verify every command by actually running it, fill or remove every CUSTOMIZE block, and deliver one evidence-backed onboarding PR. Use for explicit "tune/onboard/set up this scaffold for project X" requests, adoption, markers, or unverified/drifted commands; apply the entry decision before inventory/tuning. An applicable explicit owner decline linked from the current work order/kickoff defers onboarding within its stated scope, not already-authorized work.
---

# Project Onboarding

This scaffold ships generic on purpose: project truth is injected once, here,
by procedure — not sprinkled ad hoc. Onboarding succeeds when an agent that
knows nothing about the project can work from `.github/copilot-instructions.md`
alone and every stated command demonstrably runs.

Three invariants govern everything below:

- **The Sync Triangle.** `.github/copilot-instructions.md` (validated
  commands), `.github/workflows/ci.yml` (gates), and
  `.github/workflows/copilot-setup-steps.yml` (cloud-agent env) must state
  the *same* toolchain and commands. Any edit to one is an edit to all three.
- **Evidence or it does not land.** A command enters the Triangle only after
  it has been executed in a clean environment during this onboarding, with
  its output (or failure + workaround) captured for the PR.
- **Onboarding tunes; it does not build.** The deliverables are the tuned
  scaffold, the evidence PR, and the draft Epics — never application code or
  infrastructure changes. Application goals in the adopter's material are
  Epic content; work that cannot run here (missing tools, external systems,
  credentials) becomes a *Deferred from onboarding* entry (P6), not work to
  attempt in-session. P3 runs existing commands to verify them — it does
  not build what they are missing.

## Entry decision

Apply First contact in `.github/copilot-instructions.md` before P0 or any
inventory/tuning. Loading this skill is not consent to onboard. Use the
canonical [fresh-adopter](../session-orchestration/SKILL.md#scenario-fresh),
[scoped-decline](../session-orchestration/SKILL.md#scenario-decline),
[inherited-decline](../session-orchestration/SKILL.md#scenario-inherited),
[invalid-decline](../session-orchestration/SKILL.md#scenario-invalid), and
[explicit-request](../session-orchestration/SKILL.md#scenario-request) rows.
A covered decline returns to the authorized Task without entering P0–P6;
claim/plan, ownership, approval, and verification still apply to the existing
roles. When onboarding is requested or accepted, follow P0–P6 unchanged.

## Procedure

### P0 — Status

**Preflight: is the scaffold on the remote default branch?** The install
banner asks the human to commit, but nothing enforces it — and reaching the
remote default branch is a functional prerequisite, not etiquette: GitHub
Actions runs workflows only from the default branch, app/cloud sessions
branch from it and would see no scaffold at all, an uncommitted scaffold
bloats the P5 evidence PR beyond review, and activating branch protection
first locks the adoption commit out of the default branch. Fetch, resolve
the remote default branch, and test whether
`git log origin/<default> -1 --oneline -- .github/copilot-instructions.md`
prints a commit. Empty output means the prerequisite is unmet, in one of
three ways:

- never committed — `git log -1 --oneline -- .github/copilot-instructions.md`
  prints nothing;
- committed but unpushed — the branch has no upstream, or is ahead of it;
- pushed to a non-default branch — the commit exists, but
  `origin/<default>` cannot reach it (the case the two checks above miss:
  everything looks committed and pushed, yet Actions and sessions reading
  the default branch see nothing).

If any holds, ask one consent question — *"The scaffold isn't on the
default branch yet; land it there now? (recommended — onboarding builds on
it)"* — and on yes land the adoption commit
(`git commit -m 'Adopt agentic-dev scaffold'`; the installer left
everything staged) on the default branch yourself: on the default branch a
plain `git push`; on any other branch put the scaffold commit on a branch
cut from `origin/<default>` and push or PR-merge it to the default branch
immediately — never sweep unrelated commits along, and never defer it to
the P5 evidence PR. If the adopter declines, stop onboarding and note how
to resume (land the scaffold on the default branch, re-run the
`project-onboarding` skill). If the push fails (no remote or no permission), record
the blocker; you may continue same-checkout onboarding only after saying
plainly that GitHub Actions, app/cloud sessions, and post-Epic task
execution stay broken until the scaffold reaches the default branch.
**No GitHub write — labels, ruleset, Epic — happens before the scaffold is
reachable from the remote default branch.**

Then run `bash .github/scripts/tuning-status.sh` (on Windows,
`pwsh .github/scripts/run.ps1 tuning-status.sh`). Interpret report-mode
outcomes using the canonical [tuned](../session-orchestration/SKILL.md#scenario-tuned),
[untuned](../session-orchestration/SKILL.md#scenario-fresh), and
[error](../session-orchestration/SKILL.md#scenario-error) rows; only an
exit-1 report is the untuned worklist, not a reason to repeat accepted
onboarding consent. For exit 0, use Re-tuning only if something changed.
`--ci` is warning-only and exits 0 even with findings;
it is not a substitute for report/quiet status or P5 adoption evidence.

### P1 — Inventory (read-only)

Detect before you ask. Scan for: manifests and lockfiles (`package.json`,
`pyproject.toml`/`requirements*.txt`, `go.mod`, `Cargo.toml`, `pom.xml`,
`platformio.ini`, `Dockerfile`, `Makefile`, `Taskfile*`), existing CI under
`.github/workflows/`, test directories and runners, formatters/linters
configs, monorepo workspaces, and hardware markers (board envs in
`platformio.ini`). Produce an inventory table: area → stack → candidate
build/lint/test commands → confidence. Facts the repository cannot answer
(no manifests, no version files) are recorded as "none found" — never
turned into interview questions. Firmware target envs are judged from the
markers above; which machine physically hosts devices is discovered when
routing first needs it (`exec:ide`), not interviewed up front.

### P2 — Interview (hand-over only)

The interview covers what the repository cannot answer for itself: **how
specification and design material reaches the scaffold**, and **which
model runs implementation work**. Everything else about the repository is
discovered by P1/P3 or when work first needs it — path restrictions are
declared per task in File ownership at decomposition time, secrets
specifics surface when work first touches them (baseline guardrails
already ship in the instructions), and the Projects roadmap board is
offered by the first decomposition run (consent-gated), not
interviewed up front. Every
question must be answerable by a project owner without digging through
the repository.

Ask in sequence, second step branching on the first answer:

1. **Connector choice.** How should specification or design material be
   handed over — through the built-in chat flow (default, needs no
   setup), or by adopting an existing spec-kit workspace already in this
   repo? "Don't know" is a safe answer — it means the default. *(This
   picks a context connector — activation happens in P4, not here.)*
2. **Material intake.**
   - *Spec-kit*: confirm the workspace P1 found (name the directory), or
     ask for its path.
   - *Default*: invite the material — requirements documents, design
     notes, meeting minutes, existing docs. The adopter can give file
     paths or paste text into the answer; on surfaces that support file
     attachments, files can also be attached to a regular chat message
     **after** answering. The question dialog itself takes only a choice
     or typed text — never imply it accepts uploads. Markdown is
     preferred, any readable text works (binary formats are out of
     scope). It will be stored as raw reference material for future
     planning. Extend this invitation unconditionally. When the adopter
     says yes, wait and receive the material (path, pasted text, or
     attachment) before leaving P2. Documents already committed to the
     repository are not part of this question — P1's inventory names
     them and agents read them in place.

   *(Ask in plain form — no scaffold jargon, no scaffold paths, and no
   landing mechanics (copy vs move vs reference index) in the questions
   or the choices; landing is the P4 seed step, not the adopter's
   problem.)*
3. **Implementation model.** *"Which model should agents use for
   implementation work? Type a model name if you have a preference;
   `auto` is a safe answer and means the app decides."*

   This answer is here because no later step can ask it: P1 reads
   manifests, P3 runs commands, and neither can learn a team's
   implementation preference. Take it as typed and **never suggest a
   model name** — not in the question, not as an example, not as a
   default. Naming one dates this skill to the month it was written, and
   the adopter knows today's names better than it does. `auto` is a
   complete answer.

**Close P2 before starting P3** — verification is the long stretch, so
give the adopter something to review during it:

1. Run `.github/scripts/setup-labels.sh` (idempotent; the installer never
   writes to GitHub — this is where the canonical label set is
   bootstrapped). Record its output in the evidence log.
2. Ask the branch-protection consent question - one question combining a
   governance profile choice and an enforcement choice - then act on the
   answer immediately with `.github/scripts/setup-ruleset.sh`. Present
   this comparison in plain words (no scaffold paths in the question
   itself):

   | | Legacy default (no `--profile`) | `single-maintainer` | `solo` | `team` |
   |---|---|---|---|---|
   | Required pull request | yes | yes | yes | yes, plus stale-review dismissal, code-owner review, last-push approval, and thread resolution |
   | Required status checks | yes (4 CI wall jobs) | yes (4 CI wall jobs) | yes (4 CI wall jobs) | yes, strict and pinned to a single verified check-run issuer |
   | Required approving reviews | 1 | 0 | 1 | 1 |
   | Bypass actors | repository admin, pull-request-only | none | repository admin, pull-request-only | repository admin, pull-request-only |
   | Actions variable `SCAFFOLD_GOVERNANCE_PROFILE` | not written | written as `single-maintainer` | written as `solo` | written as `team` |

   The question must also state:
   - Private repositories on a Free plan are refused by the rulesets API.
     With `--profile`, the Actions variable is written before the ruleset
     request, so an API refusal can leave `SCAFFOLD_GOVERNANCE_PROFILE`
     recorded without a ruleset; record both facts in the evidence log.
   - `team` refuses before the first CI run on the default branch, because
     it needs existing check runs to pin the issuer (and eligible
     organization-owned repositories also expect a merge queue); pick
     another profile or wait for green CI.
   - `single-maintainer` has no admin bypass: choosing **Enable now**
     before CI gates are green blocks merging a documented-red onboarding
     evidence PR (P5). **Create disabled, review later**, then activating
     after CI is green, avoids that deadlock.
   - The admin pull-request-only bypass (legacy default, `solo`, `team`)
     is an explicit, audited button (that is how a solo adopter merges
     their own PRs when an approving review is required, since
     self-approval is impossible); direct pushes stay blocked.
   - "Required approving reviews" means GitHub PR **review approvals**
     (PR reviews in `APPROVED` state, from a human or - if enabled in
     enterprise, organization, or repository Copilot code review
     settings - Copilot) counted by the ruleset; it is distinct from
     **workflow-run approval** (authorizing an Actions run held at
     `action_required`), **acceptance** (human owner/reviewer judgment
     that the Task's objective, evidence, and scope are met), and
     **merge authority** (executing the merge once ruleset checks and
     applicable acceptance/owner authorization are satisfied).
   - If the adopter picks no profile, keep the legacy default (omit
     `--profile`). Never migrate an existing ruleset automatically.

   Enforcement choices (`<p>` = chosen profile):
   - **Enable now** - profile:
     `.github/scripts/setup-ruleset.sh --profile <p> --enforcement active`;
     legacy default: `.github/scripts/setup-ruleset.sh --enforcement active`.
   - **Create disabled, review later** (recommended for
     `single-maintainer`) - profile:
     `.github/scripts/setup-ruleset.sh --profile <p>`; legacy default:
     `.github/scripts/setup-ruleset.sh`.
   - **Skip** - run nothing; note the command for later.

   Later activation: for a profile-created ruleset, re-running
   `.github/scripts/setup-ruleset.sh --profile <p> --enforcement active`
   exits 1 (`same-name ruleset requires --reconcile`); promote it in
   Settings -> Rules -> Rulesets or with
   `.github/scripts/setup-ruleset.sh --profile <p> --reconcile --enforcement active`.
   The legacy no-`--profile` path still promotes in place with
   `.github/scripts/setup-ruleset.sh --enforcement active`.

   Read-back (row-based, when a ruleset was created or updated): run
   `gh api repos/<owner>/<repo>/rulesets --jq '.[] | {id, name, enforcement}'`,
   then `gh api repos/<owner>/<repo>/rulesets/<id>` to confirm
   `enforcement`, `bypass_actors`, `required_approving_review_count`
   (plus the `team` review flags when `team` was chosen), and
   `required_status_checks` match the chosen column; then run
   `.github/scripts/governance-status.sh -R <owner>/<repo>` (adding
   `--profile solo` on the legacy no-variable path). Judge the rows, not
   only the exit code: a disabled ruleset reports `OFF` branch-rule rows
   and exits 1 by design, and an eligible organization-owned repository
   without a configured merge queue exits 3. Never enable enforcement
   without consent to reach exit 0.

   Record the profile and enforcement choice, the `setup-ruleset.sh`
   script output, and the applicable row-based read-back in the evidence
   log. On **Skip** or an API refusal that leaves no ruleset `<id>`, skip
   `/rulesets/<id>`, record the choice, any script/refusal output (and
   whether `SCAFFOLD_GOVERNANCE_PROFILE` was written) in the evidence log
   the same way, and carry the undone protection into P6's Deferred from
   onboarding ledger. An API refusal never blocks onboarding.
3. Draft the **phase Epics** on GitHub from the stated goal and the
   handed-over material, using the Epic form fields (outcome, success
   criteria, scope, coarse phase outline) — one Epic per phase of the
   outline, as siblings; an Epic is never a sub-issue of another Epic. A
   one-phase outline yields exactly one. Wire them `blocked-by` in phase
   order, since ordering lives in dependencies, not prose. Keep every Epic
   coarse — no Task decomposition, no invented REQ-### IDs; cite
   handed-over documents by name. Open each body with a draft marker:
   *"Draft from onboarding — review and edit freely; nothing is decomposed
   until you approve."* End the **first phase's** body with the next-move
   pointer: *"When this Epic looks right, decompose it with the
   `plan-management` skill."* —
   the pointer rides in the body because the closing chat handoff may never
   reach whoever picks the Epic up. Later phases stay coarse until their
   turn and say so instead.
4. Hand the adopter every Epic URL, first phase first, with: review these
   while I verify.

Skip the drafts (labels and the consent question still run) only when the
adopter stated no goal and handed over nothing — then note the Epic form
for later.

### P3 — Verify by running

In a clean checkout, execute candidate commands in dependency order. Record
for each: exact command, environment prerequisites, runtime, result. Failures
are content: capture the error and the working workaround — these notes go
into copilot-instructions so no agent rediscovers them. Never promote an
unrun command.

### P4 — Apply

- Fill every `CUSTOMIZE` block in the Triangle files with P3-verified
  content; delete the placeholder steps/warnings they replace.
- Area instructions: fix `applyTo` globs; delete inapplicable examples
  (e.g., `firmware.instructions.md` when there is no firmware); add one
  `.instructions.md` per detected area that has real rules (one concern per
  file).
- Repository layout map in copilot-instructions: make it match reality.
- `.github/CODEOWNERS`: replace the template owner with this project's
  user or team on every rule (clearing its `CUSTOMIZE:` sentinel) — a
  copied file that still names the template author cannot gate reviews.
- Run `.github/scripts/setup-sources.sh` to activate the connector chosen
  in P2 step 1 (records it in the SOURCES.md registry); the
  `context-collection` skill is
  the follow-on that lands future context through it. Skip only when the
  adopter kept the default and no spec-kit workspace exists — then note
  the wizard can be run later.
- Seed material handed over in P2 step 2 into `.github/docs/context/<topic>/`, landed
  as Markdown with provenance headers (`context-collection` skill),
  whatever form it arrived in (path, pasted text, attachment).
  Repo-resident documents are **not** copied into `.github/docs/context/` — they
  stay in place and are read where they live. Do **not**
  write agreements — distillation is a separate, human-gated phase.
- Record the P2 implementation-model answer verbatim in
  copilot-instructions' **Models** block. An unanswered question is
  `auto`, which is a complete answer and not a gap.
- Do **not** touch `AGENTS.md` (Budget rule; behavior is project-independent).

### P5 — Prove

`.github/scripts/tuning-status.sh` exits 0; the new CI gates run green once end to
end (or documented-red with a linked issue); `copilot-setup-steps.yml`
executes via its own workflow_dispatch. Definition of tuned = all three.

Those three, plus the project's own commands from P3, are the whole of P5.
Do not reach past them into the kit's internals: `.github/scripts/tests/`
verifies scaffold machinery — the installer, the ritual wall, the fixture
shim — which an adopting project neither owns nor can act on, and which is
covered by the kit's own CI. Run in an adopting repository the suite declines
and says so; the minutes it would have cost are not a gap in the evidence.

### P6 — Record

One PR titled `scaffold: onboard <project>`: the Triangle diffs, the
inventory table, the interview answers, and the P3 evidence log in the
description. Append a `.github/docs/agreements/retro-log.md` row (failure class:
`onboarding`). List any project-agnostic improvements you noticed as
upstream candidates (see the retro skill, Upstreaming).

Then write the **Deferred from onboarding ledger**: collect every item
left undone or unverified across P0–P5 — commands that could not run
(missing tools), external operations (pushes, deploys, credentials,
resource provisioning), skipped or declined consent steps — and append
them to the **first phase Epic's** body as a `## Deferred from onboarding`
section, one checklist line each with the blocking reason — the ledger is
about onboarding, so it rides the Epic that is ready to move, not every
phase. When the Epics were skipped, carry the same section in the evidence
PR description instead.
Chat is not a carrier: a deferred item that exists only in the final
message evaporates with the session.

**Start the Project session** as onboarding's last act, once the evidence
PR exists and the Epics are drafted: create a session named `Project`
(`session-orchestration` §Project session protocol) and hand it the Epic
numbers and which phase is first. It waits for the evidence PR to merge
before starting the first Epic's session — a phase run against a half-tuned
repository verifies nothing. Onboarding does not decompose, and does not
become the Project session itself: its context is spent, and conducting is
a different job. When the Epics were skipped, create no Project session and
say so — there is nothing to conduct until an Epic exists.

P6 is not complete when the branch is pushed — it is complete when the
**evidence PR exists**. If PR creation is blocked (approval gate, missing
permission), say so explicitly and print the exact `gh pr create` command
for the adopter instead of ending the turn silently. Either way, the chat
message that announces the evidence PR (its URL, or the blocked-PR
command) ends with the **closing handoff** — this numbered block, links
filled in. Queued checks, CI failures, or other problems do not waive it:
report them *above* the block, never instead of it.

1. Review and merge the evidence PR (the license merge).
2. Review and edit the P2-close draft Epics — link them here, first phase
   first (or say they were skipped and point at the Epic form).
3. Once the evidence PR is merged, tell the `Project` session to start —
   it decomposes the first phase's Epic on your approval, one phase at a
   time, and starts each later Epic's session as its turn comes.

The same three moves ride durable carriers: the evidence PR description
**ends with a `## Next steps` section**, and the first phase Epic's body
already carries its decomposition pointer (P2-close). Durable copies exist
because chat can die; the chat block exists because adopters read chat,
not PR descriptions — neither substitutes for the other, and a PR
announcement without the block is an unfinished P6. This checklist lives
here, not in conversation memory, precisely so a compacted session still
finishes the ritual.

## Existing codebases (the legacy path)

Onboarding an existing codebase follows P0–P6 unchanged — but the first work
order *after* onboarding is **characterization tests, not a feature**: fix
the current behavior of the areas agents will touch (approval/golden-master
style where no spec exists). Automated checks are the ceiling on agent
autonomy (verification skill), so each characterization test widens the
delegable license; areas without one stay routed `exec:ide` until the wall
exists. Put this recommendation into the P2-close draft Epic (as its first
phase or a sibling draft) and restate it in the onboarding PR.

## Re-tuning

Re-run P1→P6 (scoped to the delta) when: a new manifest/lockfile type
appears; CI and copilot-instructions disagree; `copilot-setup-steps` fails
for the cloud agent; or a retro identifies stale commands. Drift between the
Triangle files is itself a retro trigger.

## Must NOT

- Invent agreements, requirements, or ADRs.
- Weaken or delete existing gates to make onboarding "pass".
- Leave a command in the Triangle that was not executed in P3.
- Introduce non-English durable artifacts.
