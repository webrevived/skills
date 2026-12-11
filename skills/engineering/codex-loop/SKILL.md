---
name: codex-loop
description: Review uncommitted changes (or a committed range) with Codex, fix valid findings, and verify the fixes in bounded rounds. Use only when the user explicitly asks for it (e.g. "run a codex loop", "codex-loop this", "have codex review and fix"), or when a plan or orchestrating skill (e.g. build-plan) instructs it — never on your own initiative.
argument-hint: '[medium|high] [--auto] [--base <ref>] [--model sol|astra] [--rounds N] [review focus]'
---

**Run this only when the user or an orchestrating skill/plan explicitly asks for a codex loop. Never start it on your own.**

Codex reviews an immutable git snapshot of the changes, you triage and fix valid findings in the
working tree, and Codex verifies those fixes in bounded rounds.

## Arguments

- First argument `medium` or `high`. When omitted, choose: **default `high`**; pick `medium` only
  for clearly low-risk changes (UI/styling-only, docs/tests-only, or a small internal refactor
  touching no contracts, auth, data, migrations, or concurrency; ignore generated code and
  lockfiles). When in doubt, `high`. State the level and a one-line reason.
- `--auto`: unattended mode. Decide ordinary engineering calls yourself; escalate only for the
  authority boundary below.
- `--base <ref>`: review `<ref>` → working tree (e.g. a whole branch) instead of `HEAD` → working tree.
- `--model sol|astra`: override the model (`sol` → `gpt-6.2-sol`, `astra` → `gpt-6.3-astra`).
  When omitted, pick once for the whole loop (ignoring generated code and lockfiles):
  - **Pick `astra`** for larger, cross-phase, or complex/high-stakes reviews — multi-module
    features, whole-branch reviews (`--base`), or changes touching auth, tenant isolation,
    migrations, concurrency, data integrity, or cross-service contracts.
  - **Pick `sol`** for smaller, isolated, or lower-stakes changes — focused bug fixes,
    UI/styling, docs/tests, or self-contained single-area edits.
  Save the alias in `$RUN/model`; `run-codex.sh` maps it to the model id. State the model and a
  one-line reason.
- `--rounds N`: automatic round budget, default `3`.
- Remaining text: optional review focus. Reject `low`, `xhigh`, and unknown or duplicate flags.

## Setup

Require `git`, `jq`, and an authenticated `codex` CLI. Resolve `SKILL_DIR` to the directory of this
file and initialize the run directory:

```bash
RUN="$(mktemp -d "${TMPDIR:-/tmp}/codex-loop.XXXXXX")"
git rev-parse --show-toplevel > "$RUN/repo"
printf '%s\n' "$MODEL" > "$RUN/model"          # sol or astra, never a model id
printf '%s\n' "$LEVEL" > "$RUN/review-level"
printf '%s\n' "$ROUNDS" > "$RUN/budget"
bash "$SKILL_DIR/scripts/snapshot.sh" init "$RUN" "$BASE"   # omit $BASE for HEAD; exit 4 = nothing to review
```

Stop and tell the user if `snapshot.sh init` exits `4`.

If there is a user review focus or non-obvious constraints not already in the repo, write a **cold**
`$RUN/brief.md` starting with `## Review brief` using a file-write tool (never shell interpolation).
Never paste the diff, defend your code, or write an author summary of "what the change does" or
"intent" — let Codex inspect the snapshot and repo docs directly.

Report the run directory, model and level (with reasons), budget, and every path in `$RUN/untracked.txt` —
they are included in the snapshot and will be committed with the change, so flag anything that looks
like a secret or artifact.

## Each round (`N = 1, 2, ...`)

### 1. Review

Run `bash "$SKILL_DIR/scripts/run-codex.sh" "$RUN" "$N"` with a **10-minute (600s) shell timeout**
(shorter default tool timeouts will cut off the 540s wait loop):

- Exit `0`: valid output written to `$RUN/round-$N.json`.
- Exit `75`: still running — call `bash "$SKILL_DIR/scripts/run-codex.sh" --wait "$RUN" "$N"` (also
  with a 10-minute timeout) until it completes. **Never end your turn to wait** — in a subagent or
  `--auto`, ending your turn hands control back to the parent.
- Exit `3`: budget gate (see below).
- Exit `2`: baseline drift → Finish with `--stop baseline-drift`.
- Exit `1` or `124`: retry once with `bash "$SKILL_DIR/scripts/run-codex.sh" --retry "$RUN" "$N"`,
  unless stderr shows an auth, upgrade, model, or permission error — then Finish with
  `--stop review-failed`. A second failure also stops `review-failed`.

Read `$RUN/round-$N.json`. If `findings` is empty (whether `clean` or `incomplete` with `gaps`), go
to Finish.

### 2. Triage and fix

Judge every finding against real code — Codex can be wrong. Never `git add`, `git commit`,
`git stash`, or switch branches; fixes land in the working tree only.

- **Separate diagnosis from remedy.** Before editing, establish the violated invariant, find the
  smallest adequate correction, and consider whether the suggested fix adds more risk than the
  defect. Reject disproportionate remedies — if the underlying defect is material, apply a smaller
  fix that still closes the invariant.
- **Fix valid in-scope findings by default.** Keep fixes surgical; avoid incidental refactors or
  cleanup, and don't punt valid work to follow-ups because it's tedious. Fix genuine code-vs-doc
  contradictions in docs already inside the diff, but do not add mid-loop changelog notes to plans.
- **Reject with concrete evidence** if factually wrong, or if a real finding is genuinely not worth
  fixing (unimportant, overengineered, or disproportionate for a rare edge case). **Never reject
  security, auth, tenant isolation, data-loss, data-integrity, or deploy/rollback issues for rarity.**
- **Pre-existing issues:** mark `outside-review` unless the change relies on, worsens, or newly
  exposes it (fix if so, or `follow-up` if serious and clearly outside this phase/PR).
- **Authority boundary:** unless already settled by the plan or user, never change user-visible
  product behavior beyond stated requirements, weaken auth/tenant isolation/validation/data
  guarantees, delete or loosen tests without proving coverage remains, or run destructive ops on
  shared environments. In `--auto`, decide everything else yourself and escalate (`questions`) only
  when the sole correct fix crosses this boundary; interactively, also ask on genuinely ambiguous
  product calls.
- **Anti-thrash & factual recheck:** on a repeated finding for the same invariant, reassess the
  entire invariant before patching — don't ship a second narrow band-aid; stop as `thrash` if three
  consecutive rounds patch the same invariant and spawn the next defect. When Codex re-reports a
  rejected finding citing specific code that contradicts your rebuttal, inspect that `file:line`
  before rejecting again; stop as `stalemate` if Codex repeats a rejection with no new evidence.
- For tests added or updated for a finding, confirm they fail without the fix (or trace the exact
  failure path). Run relevant focused checks after related fixes complete rather than after each edit.

Write `$RUN/dispositions-$N.json` assigning every finding ID in `round-$N.json` to either one
disposition (`fixed`, `rejected`, `outside-review`, `follow-up`, `user-deferred`) or one question:

```json
{
  "round": 1,
  "dispositions": [{"id": "F1", "disposition": "fixed", "note": "What changed or why rejected."}],
  "questions": [{"id": "F2", "question": "The decision needed and why it crosses the boundary."}],
  "checks": [{"command": "focused check", "result": "passed, failed, or not run with reason"}]
}
```

Never choose `user-deferred` yourself. Validate with `bash "$SKILL_DIR/scripts/outcome.sh" check "$RUN" "$N"`;
fix any reported errors (if still invalid, Finish with `--stop invalid-dispositions`). Interactively,
if `questions` is non-empty, ask the user, apply their answers, move answered items to `dispositions`
(`user-deferred` when declined), and re-run `outcome.sh check`.

Then capture the post-fix snapshot:

```bash
bash "$SKILL_DIR/scripts/snapshot.sh" check "$RUN"     # failure -> Finish --stop baseline-drift
bash "$SKILL_DIR/scripts/snapshot.sh" take "$RUN" "$N"
```

### 3. Continue or stop

- Questions remain (`--auto`): Finish (escalates).
- Stalemate or thrash: Finish with `--stop stalemate|thrash`.
- Any `fixed` disposition, or any `high`-severity `rejected` finding not yet reviewed by Codex:
  advance to `N + 1` and run the next verification round.
- Otherwise (all findings closed via `outside-review`, `follow-up`, `user-deferred`, or non-high /
  already-rebutted `rejected`, with zero fixes): Finish.

## Budget gate

When fixes await verification past `$RUN/budget`, `run-codex.sh` exits `3`. With `--auto`, extend
once per run (`[[ -e "$RUN/auto-extended" ]] || { bash "$SKILL_DIR/scripts/run-codex.sh" --extend "$RUN" 1; touch "$RUN/auto-extended"; }`),
otherwise Finish with `--stop budget`. Interactively, ask the user for more rounds and extend only
by what they approve.

## Finish

Run `bash "$SKILL_DIR/scripts/outcome.sh" write "$RUN" [--stop <reason>]` to write `$RUN/outcome.json`
(`outcome: clean | open | escalate`). Report: run directory, model and level (with reasons), rounds,
outcome, a compact table of every finding → disposition → one-line reason, checks run and their
limits, and each item in `still_open` and `follow_ups` with its next action. Fixes stay uncommitted.
Never call the review clean unless `$RUN/outcome.json` says `"outcome": "clean"`.
