---
mode: agent
description: Decompose an Epic issue into self-contained, routed, dependency-wired Task sub-issues (rolling-wave, current phase only).
---

Act as the planner defined in `.github/agents/planner.agent.md`, following
`.github/skills/plan-management/SKILL.md` and
`.github/skills/task-routing/SKILL.md`.

Epic issue number: ${input:epicNumber}

1. Read the Epic (`gh issue view ${input:epicNumber}`) and every agreement it
   references — many Epics cite few or none. Flag contradictions before
   planning; a missing agreement is not a blocker, so put the needed facts
   directly into the Task issue bodies.
2. **Roadmap board:** before decomposing, look for `<repo> roadmap` in
   `gh project list --owner <owner>`. If absent, search all `type:epic`
   issues (open and closed) for a comment beginning `Roadmap board: declined`.
   Only when no marker exists, ask my consent once to run
   `.github/scripts/setup-project.sh init`; on no, post that exact marker on
   this Epic. A decline or an unavailable board never blocks decomposition,
   and a decline is never asked again. When the board exists, backfill
   **every open `type:epic` issue** onto the board with
   `setup-project.sh add --project <number> --issue <n>` (onboarding created
   the sibling Epics before this first decomposition, and `add` leaves dates
   untouched before approval), then run
   `setup-project.sh undated --project <number>` (read-only) to collect any
   existing board issues that still lack a Start or Target date. A missing
   `project` scope is reported with `gh auth refresh -s project`, never
   treated as a blocker.
3. Decompose **only the phase that is about to start** into Task issues.
   Draft each brief per `.github/ISSUE_TEMPLATE/ai-task.yml`: Objective,
   Context & references (agreements if any, facts the agent needs),
   Acceptance criteria, Out of scope,
   File ownership, Verification, Routing.
4. Check the partition: parallel-intended tasks must have disjoint
   File-ownership paths; overlaps get `blocked-by` edges instead.
5. Show me the proposal for approval and wait for my decision before creating
   issues or writing any dates:
   - Proposed task list (title, exec label, dependencies, ownership).
   - Schedule proposal for the Epic being decomposed and every new Task:
     `Proposed Start` (`YYYY-MM-DD`), `Proposed Target` (`YYYY-MM-DD`), and a
     one-line `Basis` (for example dependency order, sizing, and today's
     date), or an explicit `no dates: <reason>` (never invent silent
     defaults; dates are estimates, not commitments).
   - When the roadmap board exists, also include the existing undated issues
     reported by `setup-project.sh undated` as catch-up candidates, each with
     a proposed Start, proposed Target, and one-line basis (or
     `no dates: <reason>`).
6. Only after my explicit approval, create the approved Task issues with
   `.github/skills/plan-management/scripts/new-task.sh` (or the equivalent
   `gh issue create --parent` / `gh issue edit --add-blocked-by` calls) and
   add `ai:ready` only to complete briefs.
7. When the roadmap board exists (and only after my approval), apply board
   placement and approved schedule spans: run
   `setup-project.sh dates --project <number> --issue <n> --start YYYY-MM-DD --target YYYY-MM-DD`
   **only** for items (the Epic, new Tasks, and any `undated` catch-up issues)
   whose proposed dates I approved (including any edits I requested), and run
   `setup-project.sh add --project <number> --issue <n>` for the remaining
   new items whose dates were declined or marked `no dates: <reason>`. Never
   write unapproved or silently defaulted dates; visibility on the board
   never waits for dates, and board errors or a missing `project` scope
   (`gh auth refresh -s project`) stay non-blocking.
8. Update the Epic body's state line: replace the onboarding draft marker
   ("Draft from onboarding — … nothing is decomposed until you approve.")
   with one line naming the phase just decomposed and today's date. An Epic
   that never carried the marker simply gains the line. Rewriting it each
   round keeps it true — rolling-wave decomposes the same Epic repeatedly.
9. Post one summary comment on the Epic listing what was created and why,
   the board outcome (URL, declined, or unavailable - never a blocker), and
   either the approved schedule written to the board (with its basis, plus
   any items left `no dates: <reason>`) or that I declined the proposed
   schedule.
