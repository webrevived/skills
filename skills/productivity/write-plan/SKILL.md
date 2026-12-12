---
name: write-plan
description: Write a phased implementation plan (.md) for a large feature, where each phase is one AI coding-agent session.
disable-model-invocation: true
argument-hint: <feature or roadmap item to plan>
---

Write an implementation plan for the requested feature or roadmap item as a Markdown document.
The reader is **an AI coding agent in a fresh session** told "build phase N of this plan" — not
a human project manager. Every choice below follows from that.

## Before writing: align, then research

1. If the task has decisions that shape the whole approach — architecture, data model, library
   choice, scope boundaries — settle them with the user **before** drafting the plan. Ask one
   question at a time, leading with your recommended option. Skip this when the direction is
   already clear from the request, the docs, or prior decisions.
2. Research the entire change enough to establish every phase's boundaries, dependencies, and
   exit criteria. Research phase 1 deeply enough that you could implement it yourself. For later
   phases, specify exact contracts and files where they are already knowable; do not invent
   internals that depend on earlier implementation results. Delegate heavy or open-ended
   research when the host supports it.
3. Facts you can look up are never questions for the user; decisions are.

## Required skeleton

Only these five elements are mandatory. Adapt everything else — section names, extra sections,
depth, ordering — to what's being planned; a schema design plan and a migration plan should not
look alike.

1. **Title + goal** — one paragraph on what exists when the plan is done.
2. **Progress tracker**, directly under the goal: a phase/status table using only `not started`,
   `in progress`, `done`, or `blocked`. End it with a literal instruction that the executing
   agent logs deviations and judgment calls in one line each (and marks the phase `done` only
   when running standalone; an orchestrator like `build-plan` marks it `done` on commit).
3. **Needs from user**, directly under the tracker: separate **blockers needed before building**
   (credentials, secrets, external accounts or app registrations, test data, open product
   decisions — each tagged with the phase that needs it) from **human gates before deploy**
   (migrations, deploy windows, prod applies — built and applied locally, reported at the end,
   and never block unattended execution). Write "None" when empty.
4. **Decisions & context** — everything a fresh session needs that it can't get from the repo:
   load-bearing decisions made, rejected alternatives that would otherwise be relitigated,
   constraints, and pointers to the files and docs that matter. When the change touches schema,
   stored state, wire/queue payloads, or live-running workers, state the rollout/rollback
   expectation (e.g. expand-contract, version bump, or drain window). Link durable architecture
   docs or ADRs instead of duplicating them.
5. **Phases** — each with: goal, what to build (concrete — file paths, names, shapes), a coarse
   task checklist (outcomes like `"Rate limiter with denial path + tests"`, not micro-steps),
   exit criteria with the exact commands to run, and a **Verify** section: for user-visible
   work, the 1–3 core end-to-end browser flows (how to sign in and as whom, URLs, steps,
   expected results — keep exhaustive empty/error/permission-denied matrices in automated tests
   unless a state specifically needs live confirmation, and note any local DB cleanup);
   otherwise the end-to-end check (API call, job run, query) with its expected result. Every
   phase leaves the repo green (build, lint, test).

Include this standing execution rule in the plan: at the start of each phase, verify the plan
against the live repo and prior-phase deviations. Do not reopen settled decisions without new
evidence. If an assumption is invalidated, update the plan and surface the deviation rather
than silently changing direction.

## Sizing phases

A phase is **one agent session**, not a human workday. A capable model implements a multi-file
feature — schema, logic, tests, wiring — in a single run. Never phase by kind of work (a
scaffolding phase, a testing phase); phase only at real seams:

- The user should review output or make a decision before the next part starts.
- The output of one phase genuinely determines the design of the next.
- The work is too large for one session's context even executed efficiently.

Merge test: if an agent could execute two adjacent phases in one session with no ambiguity and
no lost checkpoint, they are one phase. Most large features land at 2–4 phases.

## Saving

Follow the repo's existing conventions for plan location and retention. If it has no location
convention, default to `docs/plans/<feature>.md`, or `docs/plans/<area>/<feature>.md` when plans
are naturally grouped by area. If `docs/plans/` is unavailable or inappropriate, ask where
plans should live. Make the final phase move any lasting architecture, operational, or product
facts into their canonical docs; retire or archive the implementation plan only when the repo's
convention requires it.

## Handoff

End your final message with the kickoff in a code block, plus any open "Needs from user" items.
With `build-plan` installed, give the host's command to execute every remaining phase unattended:
`/build-plan <plan-path>` in Claude Code or `$build-plan <plan-path>` in Codex.

To run a single phase instead, in any agent: `Read <plan-path> and build phase 1.` Add a trailing
sentence only when something matters that the plan can't know (e.g. "phase 1's migration is
already half-applied locally").
