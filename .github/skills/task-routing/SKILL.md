---
name: task-routing
description: Decide where and with what each Task issue should run — execution surface (exec:cloud / exec:app / exec:cli / exec:ide label), suggested agent role, and suggested model/reasoning effort. Use this while decomposing an Epic, when filling the Routing block of ai-task issues, when a task changes nature mid-flight and needs re-routing, and whenever someone asks which tool (cloud agent, Copilot app, CLI, IDE) should handle a piece of work.
---

# Task Routing

Every Task issue carries exactly one `exec:*` label plus a filled Routing
block. Routing is decided at planning time so that dispatch is mechanical:
orchestrators and humans read the label and act, instead of re-debating tool
choice per task.

**Routing is decided per worker** (ADR-0003): the `exec:*` label routes the
*implementation* — the worker session(s) that write the PR — not the
supervisor, which may run on a different surface (e.g., an `exec:cloud`
task's supervisor lives in an app session while its worker is the cloud
coding agent). When a supervisor implements directly under the declared
small-task exemption, the label routes that single session.

**Small-task candidate, not blanket permission.** For ordinary changes,
consider the existing supervisor-direct exemption (AGENTS.md §4) as the
standard candidate only when ALL eligibility conditions hold: low risk,
clear acceptance criteria, a bounded change set, no ownership conflict,
and verification available. Exclude authentication/authorization, secrets,
data deletion, deployment, rulesets, CI guards, and operating contracts.
Only a Task supervisor may declare "no worker will be spawned" in its
plan comment; conductors never implement. This routes the existing exemption,
not a new permission or a change to AGENTS.md §4.

**A Task supervisor runs on the default agent** with
`.github/skills/session-orchestration/SKILL.md` as its manual — the ritual is
fully described there, so no separate role definition exists. Do not pick
`orchestrator` for it: that role conducts the Project and Epic layers, and
its loop is written for a different job.

## Routing inputs

Score the task on five axes before choosing:

1. **Ambiguity** — is the brief fully specified, or will it need human
   judgment calls mid-task?
2. **Local dependency** — does it need physical hardware (flash, serial, HIL),
   local credentials, or a specific machine?
3. **Parallelism value** — is it one of many independent tasks worth running
   concurrently?
4. **Sensitivity** — does it expose data that must not leave the machine?
5. **Reasoning depth** — mechanical transformation, or design-grade thinking?

## Surface matrix

| Label | Surface | Strengths | Choose when |
|---|---|---|---|
| `exec:cloud` | Copilot cloud agent (assign issue to Copilot) | Fully async, parallel at scale, ephemeral clean env, delivers a draft PR, iterates on CI failures | Brief is self-contained and unambiguous; no local/hardware needs; ideal for tests, refactors, docs, well-specified features |
| `exec:app` | Copilot app session (parent/child tree, worktrees) | Steerable in real time, session tree for orchestration, per-session model/agent choice, local checkout | Orchestration itself; tasks needing occasional steering; parallel local work isolated by worktrees; when model choice matters per task |
| `exec:cli` | Copilot CLI | Scriptable, composable with `gh`, runs in CI/automation | Batch/repetitive repo operations, plan-graph manipulation at scale, scheduled or pipeline-triggered agent work |
| `exec:ide` | VS Code + Copilot Chat (agent mode) | Human-in-the-loop, full local toolchain, hardware access (e.g., PlatformIO upload/monitor) | Ambiguous or exploratory work; design spikes; anything touching physical devices |

## Hard rules

- **Hardware rule.** Building firmware and running `native`-env tests can go
  anywhere; flashing, serial monitoring, and hardware-in-the-loop verification
  route to `exec:ide` (or an `exec:app` session on the machine physically
  connected to the device). Never let a cloud task carry a hardware-verified
  acceptance criterion.
- **Sensitivity rule.** Tasks handling data that must stay local route to
  `exec:app`/`exec:ide` with a local model suggested in the Routing block.
- **Local / offline non-substitution rule.** Copilot Fusion never satisfies
  a `local`, offline, or Sensitivity-rule constraint that requires data or
  routing to stay strictly on-device. GitHub states that local inference
  does not make a session offline and that Copilot Fusion still makes its
  routing decisions in the cloud, even when local model selection is
  enabled (sources: the Fusion compatibility ledger named under Model /
  reasoning suggestion). Administrator model policies and data-residency
  restrictions are a separate control: they narrow which models Fusion may
  use and do not make a session local or offline. Such constraints stay
  binding as written.
- **No-silent-fallback rule.** When a work order requires a specific model,
  a reasoning tier, or local-only execution, and Copilot Fusion or the
  required tier is unavailable, never fall back silently to an incompatible
  model or to a cloud route. Stop and escalate per `AGENTS.md` section 6.
- **Ambiguity rule.** If you cannot write objectively checkable acceptance
  criteria, the task is not `exec:cloud` yet — either sharpen the brief or
  route to an interactive surface.

## Dispatching to the coding agent (`exec:cloud`)

`exec:cloud` means the GitHub Copilot coding agent works the issue
end-to-end and returns a draft PR. Dispatch is native to GitHub — no
session infrastructure required:

- **Canonical path — assign the issue to Copilot** (web/mobile UI, or via
  the API). Assignment hands the agent the issue itself, so traceability
  to the work order is automatic.
- **CLI path — prompt-based only.** `gh agent-task create "<prompt>"`
  starts a task from a free-text description (flags: `--base`, `--repo`,
  `--follow`, `--from-file`; verify with `gh agent-task create --help`).
  It takes no issue number, so nothing links the task to the ledger unless
  the prompt itself carries the work-order reference — instruct the agent
  to read issue #n and its comments, and to open its PR with `Closes #n`.
- **What the assigned agent receives:** the issue is the work order (title,
  body, comments), plus this repository's always-on context —
  `.github/copilot-instructions.md`, path-scoped instructions, and the
  preinstalled environment from `.github/workflows/copilot-setup-steps.yml`.
  It cannot see chat history or your local checkout; if the brief is not in
  the issue, the agent does not have it.
- **Prefer it when** the Task is parallel-safe (disjoint file ownership),
  needs no hardware or local secrets, and has crisply checkable acceptance
  criteria — the same bar as the ambiguity rule above. Batches of such
  tasks fan out to the coding agent while interactive surfaces carry the
  ambiguous ones.
- The ledger ritual still applies: the agent's PR must trace to the issue
  (`Closes #<n>`), and the start-claim/plan wall judges it like any other
  session (`.github/scripts/check-task-ritual.sh`).

## Dispatch loop for app-hosted orchestrators (`exec:app`)

For `exec:app` workers, the Copilot app's session tools are the dispatch
mechanism — the app-surface equivalent of assigning an issue to Copilot
(details and protocol: `.github/skills/session-orchestration/SKILL.md`,
"Copilot app session tree"):

| Dispatch-loop step | Cloud (`exec:cloud`) | App (`exec:app`) |
|---|---|---|
| Hand out the work order | Assign issue to Copilot / `gh agent-task` | `create_session` with a complete kickoff prompt, or `open_issue_session` |
| Gate a `risk:high` plan | Review the draft PR's plan | `respond_to_session_plan` |
| Learn a child finished | PR notification / CI | `notify_on_idle` |
| Steer / escalate | PR review comments | `send_session_message` |
| Release the worker | — (ephemeral env) | `archive_session` |


## Model / reasoning suggestion

The Routing block's model suggestion is advisory (pickers and availability
change), but the effort tier is meaningful:

| Tier | Use for | Examples of intent |
|---|---|---|
| `high-reasoning` | Planning, architecture, replanning, review, tricky debugging | frontier-class model, extended/high reasoning effort |
| `standard` | Ordinary implementation with good briefs | default model settings |
| `fast` | Mechanical edits, renames, formatting, boilerplate | smaller/faster model |
| `local` | Sensitive data, offline work | on-device model |

Which model fills an implementation tier is the adopter's answer,
recorded in copilot-instructions' **Models** block — read it there rather
than naming one here.

Per-surface facts about Copilot Fusion (availability, effort levels, plan
gates, and what is stated or still unobserved when Fusion is unavailable)
are recorded in `.github/scripts/copilot-fusion-compatibility.tsv`, in
dated and sourced rows. A row marked `unobserved` records unknown behavior,
never support.

Fusion effort levels (`Standard` / `High` / `Max`) are a setting the user
chooses. Execution patterns (`Single` / `Cascade` / `Critique`) are a
different thing: Fusion selects a pattern at runtime for each prompt, they
are not a setting, and they never replace the kit's supervisor and worker
roles. This skill defines no mapping between the tiers above and Fusion
effort levels; that is a
[pending decision](https://github.com/mochan-tk/agentic-dev-kit-for-copilot/issues/213).

## Role suggestion

Suggest a role when a specialized definition exists in `.github/agents/`
(e.g., `planner`, `orchestrator`, `reviewer`) or in the client's agent picker
(e.g., security- or docs-focused agents). Leave as `default` otherwise; do not
invent role names that no surface provides.

## Review routing

- On `exec:app` / `exec:cli`, use official Rubber Duck for in-loop critique
  where the surface supports it (`verification`, layer 3). Never infer the
  same support for `exec:cloud` or every IDE from CLI/app documentation.
- Use the custom `reviewer` for every `risk:high` Task and every Task that
  changes governance surfaces (agreements, `AGENTS.md`, agents/skills,
  workflows/rulesets, CODEOWNERS, or CI guard scripts). It is optional for
  ordinary Tasks with complete deterministic evidence.
- When a routed surface lacks Rubber Duck and a cross-model critique matters,
  name that independent review in the Task's Handoff notes. Choose it per
  Task and surface; never freeze one reviewer model repository-wide.

## Re-routing

A task changes surface when its nature changes: an `exec:cloud` task that
turns ambiguous comes back as `exec:ide`/`exec:app`; an exploratory task whose
outcome is now a crisp spec goes out again as `exec:cloud`. Re-routing is a
plan change: swap the `exec:*` label, adjust the Routing block, note one line
of rationale on the issue.
