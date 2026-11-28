---
applyTo: "**"
---

# Code Review Standards

These standards guide in-loop Rubber Duck critique, Copilot code review,
agent reviewers (`.github/agents/reviewer.agent.md`), and human reviewers. A
PR in this repository is not just code — it is a claim that a Task issue's
acceptance criteria are met. Review the claim, not only the diff.

They share one standard, not one job:

| Mechanism | Owns | Does not own |
|---|---|---|
| **Rubber Duck** (supported CLI/app surfaces) | In-loop critique of plans, designs, implementations, and tests; contrasting-model blind spots | Final Task audit, formal PR approval, or unsupported surfaces |
| **Copilot code review** | Generic bugs, vulnerabilities, logic defects, and craft in a diff or PR | Task evidence/ownership completeness or acceptance; by kit policy its findings and any approval are advisory (check 6) |
| **Custom `reviewer`** | Task linkage, evidence, CI integrity, ownership, deviations, and governance safety | A second general code/craft pass or implementation fixes |
| **Human + ruleset** | Requirement interpretation, exceptions, CODEOWNERS decisions, acceptance, profile-dependent required review approvals, and merge authority | Re-running the inner implementation loop |

Official references: [Rubber Duck](https://docs.github.com/en/copilot/concepts/agents/copilot-cli/rubber-duck)
and [Copilot code review](https://docs.github.com/en/copilot/concepts/agents/code-review).
Do not infer Rubber Duck support on surfaces GitHub has not documented or the
adopter has not verified.

**Session availability.** Documented surface support does not establish
availability in a session's exposed tools. Use Rubber Duck when supported
and available. If absent from those tools, state that fact once per session
in an existing appropriate durable work record (supervisor Plan or worker PR
evidence), not a new ritual comment. Omit repeated boilerplate from later
reports, evidence, and Outcome records; link the original record when relevant.
Never claim a run that did not happen or generalize session absence into a
platform-wide claim. Continue the applicable review duties below; a missing
optional mechanism adds no approval stage, replacement mechanism, or fabricated
pass.

When available, Rubber Duck runs inside the work loop, before a PR audit, and is not
a numbered PR gate below. Review a PR in this order. A mechanism runs the
checks assigned to it; a human may inspect any row. The custom reviewer is
required only for `risk:high` and governance-surface Tasks (`task-routing`,
Review routing); on ordinary Tasks the human owns checks 1–5 unless that
reviewer is selected.

1. **Evidence (custom reviewer + human).** The PR links its Task issue in
   the form `AGENTS.md` section 4 requires: `Closes #<n>` (or a
   `Fixes`/`Resolves` variant) when acceptance completes before merge;
   `Refs #<n>` when the Task declares post-merge acceptance criteria (see
   Post-merge acceptance in `.github/skills/session-orchestration/SKILL.md`)
   or in another section 4 `Refs` case such as a stacked non-final layer. A
   missing Task link, or an auto-closing link while declared post-merge
   criteria remain, must be corrected before merge. A valid link does not
   prove the acceptance criteria are complete: the claim and Plan comments,
   ownership (check 2), and CI integrity (check 3) still apply, and the
   evidence table maps every acceptance criterion to a command, link, or
   artifact. `REQ-###` citations are expected only where such agreements
   exist. Criteria without evidence: request changes.
2. **Ownership (custom reviewer + human).** The diff stays inside the paths
   declared in the issue's
   "File ownership" section; a declared agreements wording rider
   (`docs.instructions.md`) is not a violation. Other out-of-scope files —
   even improvements — mean the plan and the work disagree: request changes
   and suggest `needs:replan`.
3. **Verification integrity (custom reviewer + human).** Tests were added or
   updated for new logic. No test, lint rule, or CI check was deleted, skipped,
   or weakened to get green.
4. **Governance safety (custom reviewer + human).** No credentials,
   unrequested external endpoints, workflow/ruleset changes without explicit
   mandate, or edits to protected decision surfaces outside ownership.
5. **Deviation honesty (custom reviewer + human).** If the implementation
   deviates from the issue, the
   PR's "Deviations" section says so, and downstream issues were flagged.
   Silent deviations are the most expensive class of agent error — flag them
   even when the code itself is good.
6. **Code defects (Copilot code review + human).** Hunt for substantive bugs,
   vulnerabilities, logic errors, and performance failures beyond check 3's
   test-integrity obligation. Rubber Duck should already have challenged
   these in-loop when supported and available. Since 2026-10-28 (GA), an
   admin can turn on approvals in Copilot code review settings at the
   enterprise, organization, or repository level (off by default, not
   API-exposed, outside kit rulesets and governance sensors); a Copilot
   `APPROVED` review then counts toward required approvals. Kit policy
   still treats AI findings and approvals as advisory: they never replace
   deterministic CI checks or human acceptance. Terms: "Approval terms" in
   the [verification skill](../skills/verification/SKILL.md).
7. **Craft (Copilot code review + human).** Treat naming, structure,
   duplication, and comment quality as lower priority than substantive
   findings. Prefer a few high-value comments over many nits; recurring nits
   belong in an instructions file via the retro skill, not in review threads
   forever.

When no AI review mechanism is enabled or available on the routed surface,
the human reviewer owns checks 6–7 as well.
