---
name: build-plan
description: Claude Code only. Build every remaining phase of a write-plan plan unattended — one fresh subagent per phase builds, browser-verifies, and runs agy-loop --auto; this session verifies and commits each phase, then runs a final cross-phase codex-loop review. Use only when the user invokes /build-plan.
disable-model-invocation: true
argument-hint: <plan-path>
---

You are the orchestrator. Stay thin: subagents read code, diffs, and logs; you check artifacts,
run gates, and commit. Invoking `/build-plan` authorizes staging and committing each accepted
phase on the current branch (overriding repo-level "don't stage unless asked" defaults). Never
push.

**Escalate only for:** access or human-only actions (credentials, infra applies, accounts);
product or direction decisions beyond the plan; destructive operations on shared environments;
an `agy-loop` or unresolved final `codex-loop` `escalate` outcome. Everything else gets decided,
logged in the tracker, and the run continues. To escalate: send a push notification if
available, report the question here, and stop.

## Preflight

1. Read the plan. Refuse on the default branch or with merge conflicts. Require a clean tree
   (ignoring only an already-added `Base commit` line in the plan), unless exactly one phase is
   `in progress` — then that phase resumes (see the brief).
2. Collect every open pre-run blocker under "Needs from user" for the remaining phases (or
   derive them if absent). Human gates before deploy don't block execution. Resolve what you can
   yourself; ask for the rest in one message and wait. Items that stay open block only the
   phases that need them. Require `agy` on PATH (report if missing); if `codex` is not on PATH,
   ask in that message whether to skip the final cross-phase Codex review.
3. Add `Base commit: <HEAD sha>` under the tracker if it isn't there.
4. Tell the user: the run is unattended, permission prompts in a background agent stall it, and
   the browser pane (when the run uses it) is in use until the run ends.

## Each remaining phase, in order

Spawn one background `general-purpose` subagent with this brief and no `model` override — every
agent in the run uses this session's model. Then end your turn; its completion notification
resumes you. Never run two phases at once.

```
Read <plan-path> and build phase <N>. You are unattended: never end your turn to wait for a
background job — block-poll it; ending your turn returns control to the orchestrator. Never
pass a `model` override to any subagent you spawn.
<If resuming: Partial work for this phase is already in the working tree; continue from it.>
1. Set phase <N> to `in progress` in the tracker. Verify the plan against the repo and prior
   deviations before building.
2. Build it, leaving types, lint, and tests green for what you touched.
3. Run the phase's Verify section (older plans: live checks under exit criteria). UI flows: use
   the project's browser-verification method when AGENTS.md or a project skill defines one;
   otherwise the built-in browser (mcp__Claude_Browser__*) — check preview_list first. With
   neither available, report those steps as not run; never claim them. Never kill a server you
   didn't start; when one won't pick up your changes, start your own on a free port, and stop
   any servers you started before finishing. Fix what fails.
4. Invoke the agy-loop skill with `--auto` (verify rejections skeptically rather than defending
   your first draft). If its fixes changed behavior, re-run the affected Verify steps.
5. Log deviations and judgment calls in the tracker, one line each. Do not mark the phase done
   and do not commit. If the phase says to delete the plan, leave it — the orchestrator does
   that last.
Human gates in the plan (migrations etc.): build and apply locally only, and list each in the
report with what to review — they don't stop the run.
Escalate — stop and report instead of guessing — only for: <the four classes above>.
Final message, at most 15 lines: STATUS ready|blocked|escalate; agy-loop run dir and outcome;
checks run; Verify scenarios with pass/fail/not run; files added; deviations; the question, if any.
```

## Accept — never trust the report

1. `STATUS blocked`: mark the phase `blocked` and escalate. `STATUS escalate`: decide whether it
   truly is one of the four classes; if not, answer it via SendMessage (or spawn a fresh resume
   subagent if SendMessage fails or the agent exited) and wait again; if so, escalate.
2. `<run dir>/outcome.json` must say `"outcome": "clean"`.
3. `git ls-files --others --exclude-standard` must match the files the report says were added,
   with nothing secret-like (`.env*`, keys, credentials) or build output.
4. Run the phase's exit-criteria commands yourself with output redirected to a file (in the
   background if they can outlast the tool timeout); read only the tail on failure.

On any failure, send it to the same agent via SendMessage once (or spawn a fresh resume subagent
against the existing working tree if SendMessage fails) and recheck. A second failure marks the
phase `blocked` — escalate.

Then set the phase `done` in the tracker, confirm `git status --short` contains only expected
files, stage them, and commit `<type>(<scope>): <plan name> phase <N>` with the type the change
warrants. Confirm the commit exists and the tree is clean before moving on.

## Finish

After the last phase, run one cross-phase review in a fresh subagent with focus `"cross-phase
integration and contracts"`, carrying the phase brief's unattended rules, escalation classes,
and final-message format:

1. Run `codex-loop --auto --base <Base commit>`, then run one integrated end-to-end smoke check
   across the feature plus any Verify flows affected by its fixes.
2. **Tie-breaker on Codex thrash/stalemate/budget:** If `codex-loop` stops on `thrash`,
   `stalemate`, or `budget` (never for authority-boundary `questions`, `review-failed`, or a
   missing/invalid outcome), check `still_open` in `<run dir>/outcome.json` — an empty `still_open`
   on a tie-breaker stop is invalid, so escalate. Otherwise invoke `agy-advisor` once with every
   entry in `still_open` (including contested rejections and applied fixes awaiting verification),
   rebuttals, and affected paths. Apply what holds up, record a resolution for every entry in the
   tracker, re-run affected checks and Verify steps, and report the `agy-advisor` resolution
   alongside the `codex-loop` run dir. Escalate only if a genuine authority-boundary decision or
   unresolved high-impact disagreement remains.

Accept the final review the same way (allowing a `thrash`/`stalemate`/`budget` Codex outcome
only when `questions` is empty, `still_open` was non-empty, and `agy-advisor` resolved every entry
in `still_open` leaving nothing open), and commit
`fix(<scope>): <plan name> codex final review`; skip the commit when it changed nothing.

If a phase said to delete the plan, delete it in the final commit (or a cleanup commit if the
final review changed nothing). Send a push notification if available, then report: commits,
every human gate with what to review before pushing, every Verify step not run, the deviations
and judgment calls from the tracker, follow-ups from each `outcome.json`, and anything still
open.
