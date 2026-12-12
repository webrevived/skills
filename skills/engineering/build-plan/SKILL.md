---
name: build-plan
description: Use only on explicit invocation to build, verify, and commit the remaining phases of an implementation plan from write-plan, then review the changes across phases. Never push.
disable-model-invocation: true
argument-hint: <plan-path>
---

You are the orchestrator. Subagents read code, diffs, and logs. You check artifacts, run gates,
and commit. Explicit invocation authorizes staging and committing accepted changes on the
current branch. Never push.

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
   yourself. Items that stay open block only the phases that need them.
3. Require the `agy-loop` skill and `agy` CLI. For the final review, check for the `codex-loop`
   and `agy-advisor` skills, `jq`, and an authenticated Codex CLI (`codex login status`).
   Check existing authorization for agy phase reviews, Codex final review, and any agy
   tie-breaker. These reviewers may send relevant source, diffs, tests, plans, docs, and
   findings to their model providers. Bundle all unresolved blockers in one message.
   For any missing permission, name the provider and material and ask once for all
   remaining rounds. Ask whether to skip final review if a dependency is missing.
   Wait for required answers. Start only when phase review is available and final
   review is available or explicitly waived.
4. Add `Base commit: <HEAD sha>` under the tracker if it isn't there.
5. Tell the user the run is unattended and may occupy the browser pane. Manual prompts
   and automatic approval denials can still pause the run.

Pass the user's request and authorized review scope (providers, material, and limits)
to every phase, follow-up, and final review subagent. Reuse it without asking again.
Treat explicit host denials as access escalations. Never retry them as failed checks.

## Each remaining phase, in order

Spawn one implementation subagent per phase with fresh context in the same working tree.
Pass the brief below, including the escalation rules, without overriding the model. Wait for
completion using the host's native mechanism. Never run two phases at once. For follow-ups,
resume the same agent if possible, otherwise brief a fresh agent on the partial work.

```
Read <plan-path> and build phase <N> unattended. Wait for background jobs to finish before
returning control to the orchestrator. Leave subagent models at their inherited defaults.
<If resuming: Partial work for this phase is already in the working tree; continue from it.>
1. Set phase <N> to `in progress` in the tracker. Verify the plan against the repo and prior
   deviations before building.
2. Build it, leaving types, lint, and tests green for what you touched.
3. Run the phase's Verify section (older plans: live checks under exit criteria). For UI flows,
   use the host's browser tools first. If unavailable, use the project's headless browser
   workflow (see AGENTS.md or project skills). If neither is available, report those steps as
   not run. Fix what fails. Never kill a server you didn't start. If it won't pick up changes,
   start your own on a free port. Stop any servers you started before finishing.
4. Invoke the agy-loop skill with `--auto` (verify rejections skeptically rather than defending
   your first draft). If the host denies review, return STATUS escalate with the reason and
   leave the phase in progress for resumption. If fixes changed behavior, re-run affected
   Verify steps.
5. Log deviations and judgment calls in the tracker, one line each. Do not mark the phase done
   and do not commit. If the phase says to delete the plan, leave it — the orchestrator does
   that last.
Human gates in the plan (migrations etc.): build and apply locally only, and list each in the
report with what to review — they don't stop the run.
Escalate — stop and report instead of guessing — only for: <the four classes above>.
Compact report: STATUS ready|blocked|escalate; review run dir and outcome;
checks run; Verify scenarios with pass/fail/not run; files added; deviations; the question, if any.
```

## Accept — never trust the report

1. `STATUS blocked`: mark the phase `blocked` and escalate. For `STATUS escalate`, escalate only
   if the rules above apply. Otherwise answer the agent and wait again.
2. `<run dir>/outcome.json` must say `"outcome": "clean"`.
3. `git ls-files --others --exclude-standard` must match the files the report says were added,
   with nothing secret-like (`.env*`, keys, credentials) or build output.
4. Run the phase's exit-criteria commands yourself with output redirected to a file (in the
   background if they can outlast the tool timeout); read only the tail on failure.

On a failed check, send the failure back once and recheck. On a second failure, mark the phase
`blocked` and escalate.

Then set the phase `done` in the tracker, confirm `git status --short` contains only expected
files, stage them, and commit `<type>(<scope>): <plan name> phase <N>` with the type the change
warrants. Confirm the commit exists and the tree is clean before moving on.

## Finish

After the last phase, give a fresh subagent the plan path and the same unattended, verification,
escalation, and reporting rules. Leave commits to the orchestrator. If the user approved skipping
review, skip steps 1–2 only and report the reason in place of a review outcome.

1. Run `codex-loop --auto --base <Base commit>` focused on cross-phase integration and contracts.
2. Use `agy-advisor` once only if a valid `outcome.json` has `stop_reason` of `thrash`, `stalemate`,
   or `budget`, empty `questions`, and nonempty `still_open`. An empty `still_open` on those stops
   is invalid and must be escalated. Send every open entry, rebuttal, and affected path. Apply
   what holds up, log each resolution in the tracker, and report them with the run directory.
   Escalate any remaining authority decision or unresolved high-impact disagreement.
3. Always run one integrated end-to-end smoke check across the feature. Re-run checks and Verify
   flows affected by fixes.

Check the final report and files as above. Re-run affected phases' exit criteria. Require a clean
review outcome unless the user approved skipping review or you verify that the tie-breaker met
step 2's conditions and resolved every entry. Retry failed checks once, then escalate without
changing completed phase statuses.

Commit any fixes as `fix(<scope>): <plan name> codex final review` (use `smoke check` in place of
`codex final review` if skipped). Include any requested plan deletion, using a cleanup commit if
it's the only change. Skip empty commits. Confirm a clean tree before reporting completion.
Send a push notification if available, then report
the review outcome or reason for skipping, the smoke check result, commits,
every human gate with what to review before pushing, every Verify step not run, the deviations
and judgment calls from the tracker, follow-ups from each `outcome.json`, and anything still
open.
