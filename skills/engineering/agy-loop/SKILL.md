---
name: agy-loop
description: Review uncommitted changes (or a committed range) with the agy CLI (Gemini 4 Neon), fix valid findings, and re-review the fixes until clean. Use only when the user explicitly asks for it (e.g. "run an agy loop", "agy-loop this", "have agy review and fix"), or when a plan or orchestrating skill (e.g. build-plan) instructs it — never on your own initiative.
argument-hint: '[--auto] [--base <ref>] [--model <id>] [review focus]'
---

**Run this only when the user or an orchestrating skill/plan explicitly asks for an agy loop. Never start it on your own.**

Use the `agy` CLI as an independent reviewer. You fix; agy reviews. Loop until clean.

## Arguments

- `--auto`: unattended mode. Decide ordinary engineering calls yourself; escalate only for
  the authority boundary below.
- `--base <ref>`: review `<ref>` → working tree instead of `HEAD` → working tree.
- `--model <id>`: override the model (`agy models` lists ids). Otherwise pick once for the
  whole loop: **default `gemini-4-neon-xhigh`**; pick `gemini-4-neon-high` only for clearly
  low-risk changes (UI/styling-only, docs/copy/tests-only, or a small isolated internal
  refactor touching no contracts, auth, data, migrations, or concurrency; ignore generated
  code and lockfiles). When in doubt, `gemini-4-neon-xhigh`. State the model and reason.
- Remaining text: optional review focus.

## Setup & running agy

Stop and tell the user if nothing is in scope (without `--base`: `git status --porcelain` is
empty; with `--base <ref>`: `git diff --quiet <ref>` and `git ls-files --others --exclude-standard`
are both empty).

Reuse the user's authorization across rounds, including limits passed by the orchestrator.
Before each call, check new or changed review inputs locally, including non-ignored
untracked files. Keep the prompt and the files agy reads within the approved scope.
If a required input falls outside it, stop before sending and flag only the gap.
When requesting host approval, identify the reviewer, material, and user-requested workflow.

Resolve `SKILL_DIR` to the directory of this file and create `RUN="$(mktemp -d "${TMPDIR:-/tmp}/agy-loop.XXXXXX")"`.
From the repo root, run:

```bash
agy -p "$(cat "$PROMPT_FILE")" --model "$MODEL" --disable-slash-commands --output-format json > "$RUN/r${N}.json"
```

- Read `response` and `conversation_id` from `$RUN/r${N}.json`.
- Never pass `--mode` (`plan` and `accept-edits` deny shell commands headlessly, so agy can't
  run git). The prompt keeps it read-only.
- Runs take minutes — use a long timeout or poll cleanly until exit. **In a subagent or
  `--auto`, never end your turn to wait** (ending your turn hands control back to the parent).
- Retry an empty response once after ~30s. On an explicit approval denial, stop immediately
  and report the denied action and reason. For denials, errors, timeouts, or a second empty
  response, write `outcome: "open"` (`stop_reason: "review-failed"`).

## 1. Full review (Round 1)

Write a **cold** `$RUN/brief.md` starting with `## Review brief` containing only: scope
(`HEAD` → working tree including untracked files, or `<ref>` → working tree), any user
review focus, and non-obvious constraints not already in the repo. Never paste the diff,
defend your code, or write an author summary of "what the change does" or "intent" — let agy
read the diff and linked docs directly.

Assemble verbatim (never paraphrase or drop rules) and run agy:

```bash
{ cat "$SKILL_DIR/references/review-prompt.md"; printf '\n'; cat "$RUN/brief.md"; } > "$RUN/prompt-1.md"
```

## 2. Triage and fix

Judge every finding against real code — agy can be wrong.

- **Fix valid in-scope findings by default.** Keep fixes surgical; don't punt valid work to
  follow-ups because it's low-severity or tedious.
- **Reject with concrete evidence** if factually wrong, or if a real finding is genuinely
  not worth fixing (unimportant, overengineered, or disproportionate for a rare edge case).
  **Never reject security, auth, data-loss, or data-integrity issues for rarity.**
- **Pre-existing issues:** ignore minor unrelated ones; log as follow-up only if serious
  (fix if the change relies on, worsens, or newly exposes it).
- **Authority boundary:** unless already settled by the plan or user, never change
  user-visible product behavior beyond stated requirements, weaken auth/tenant isolation/
  validation/data guarantees, delete or loosen tests without proving coverage remains, or
  run destructive ops on shared environments. In `--auto`, decide everything else yourself
  and escalate only when the sole correct fix crosses this boundary; interactively, also ask
  on genuinely ambiguous product calls.
- For tests added or updated for a finding, confirm they fail without the fix (or trace the
  exact failure path) so they aren't vacuous. Run relevant tests, types, and lint before
  re-reviewing.

## 3. Focused re-review (Rounds 2–5)

Stop `clean` if you fixed nothing and have no rejections for agy to review. Stop `escalate`
if any finding crossed the authority boundary in `--auto`.

Otherwise write `$RUN/update-${N}.md` starting with `## Round update` (each fix + files +
checks run, each rejection + concrete reason, any serious pre-existing follow-ups), assemble
verbatim, and rerun with `-r <conversation_id>`:

```bash
{ cat "$SKILL_DIR/references/re-review-prompt.md"; printf '\n'; cat "$RUN/update-${N}.md"; } > "$RUN/prompt-${N}.md"
```

Repeat steps 2–3 until clean. Stop early on:

- **Stalemate** (agy repeats a rejected finding with no new evidence) → `escalate` (`stop_reason: "stalemate"`).
- **Thrash** (three consecutive rounds patching the same invariant and spawning the next defect) → `escalate` (`stop_reason: "thrash"`).
- **Round cap** (5 rounds) → `open` (`stop_reason: "budget"`).

## Finish & report

Write `$RUN/outcome.json` with keys `outcome` (`"clean"` | `"open"` | `"escalate"`),
`stop_reason` (`null` | `"stalemate"` | `"thrash"` | `"budget"` | `"review-failed"`),
`model`, `rounds`, `conversation_id`, `still_open` (array), and `follow_ups` (array). Set
`"clean"` only when agy reported clean with `still_open: []`.

Report: run dir, model and reason, rounds, outcome, a compact table of every finding →
`fixed` / `rejected` / `follow-up` / `open` (one-line reason), checks run, and **Still open**
/ **Follow-ups** only for items that genuinely need attention. Leave fixes uncommitted. Never
call the review clean unless `$RUN/outcome.json` says `"clean"`.
