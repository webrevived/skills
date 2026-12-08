---
name: agy-loop
description: Review code changes with the agy CLI (Gemini 4 Neon), fix valid findings, and re-review the fixes until clean. Use only when the user explicitly asks for it (e.g. "run an agy loop", "agy-loop this", "have agy review and fix") — never on your own initiative, not even after finishing a change.
argument-hint: '[review focus, base ref, or model]'
---

**Run this only when the user explicitly asks for an agy loop. Never start it on your own.**

Use the `agy` CLI as an independent reviewer. You fix; agy reviews. Loop until clean.

## Run agy

If there are no changes in scope, stop and tell the user. Pick the model once for the whole
loop: default `gemini-4-neon-high`; use `gemini-4-neon-xhigh` for large or high-risk
changes (auth, security, payments, migrations, concurrency, core architecture), or whatever
model the user names (`agy models` lists them).

From the repo root, write the prompt to a temp file and run:

```bash
agy -p "$(cat "$PROMPT_FILE")" --model "$MODEL" --output-format json
```

- Read `response` and `conversation_id` from the JSON.
- Don't pass `--mode` (`plan` and `accept-edits` deny shell commands headless, so agy can't
  run `git diff`). The default mode works; the prompt keeps it read-only.
- A run takes minutes — use a long timeout or run in the background and wait.
- If `response` is empty or says a tool was auto-denied, agy's safety check was likely
  unavailable: wait ~30s and rerun the same command once before asking the user.
- If `agy` fails or times out, report the error; don't retry with invented flags.

## 1. Full review

Scope is uncommitted changes (staged, unstaged, and untracked) unless the user names a base
ref or other scope. Don't paste the diff — agy runs git itself. Keep the brief cold: pass
only the scope, user focus, and non-obvious user constraints (don't defend your code).

Prompt agy to:

- Include untracked files (`git status` + read new files directly, since `git diff` omits them).
- Focus on issues introduced by, relied on, or worsened by the changes; flag a pre-existing
  issue in related code only if it's serious.
- Check for bugs, security, performance, dropped guards/invariants, missing or weakened
  tests for changed behavior, unnecessary complexity, and the user's focus.
- Respect the repo's architecture and conventions: flag complexity or structure only when
  it creates concrete risk or maintenance friction (redundant state, diverging logic, dead
  code, wrong layer) — skip style and framework-taste nitpicks.
- Verify each candidate against callers, types, and surrounding code before reporting; drop
  speculative "what-ifs" or cases already handled upstream.
- On large or multi-area diffs, fan out read-only subagents by subsystem or concern as
  needed, then verify and synthesize their findings.
- Not edit, stage, commit, or delete any files — review only.
- Report each finding with `file:line`, severity, concrete problem, and suggested fix, or
  say plainly it found nothing.

## 2. Fix

Judge each finding against the code — agy can be wrong.

- Fix valid in-scope findings by default — don't punt them to follow-ups or "still open"
  because they're low-severity, tedious, or touch adjacent callers/tests. Keep fixes
  surgical (no unrelated cleanup).
- Make ordinary engineering calls yourself; ask the user before changing intended product
  behavior or loosening tests or security checks.
- Note a one-line reason for each rejection. Ignore minor unrelated pre-existing comments;
  note a pre-existing issue as a follow-up only if it's serious (fix it if the change relies
  on, worsens, or newly exposes it).
- Run relevant tests or checks before re-reviewing.

## 3. Focused re-review

If you fixed nothing and have no rejections for agy to review, stop.

Otherwise, run the same command plus `-r <conversation_id>`. Tell agy what you fixed and
how, what you rejected and why, and any pre-existing items logged as follow-ups. Prompt it
to re-read modified files / `git diff` from disk (not Round 1 memory) and focus on the
fixes, regressions they introduced, and rejections it still disagrees with — don't
re-audit the whole diff, though a serious miss it happens to spot is still fair game.
Review only, no edits.

Repeat steps 2–3 until clean. Stop early on stalemate (agy repeats a rejected finding with
no new evidence) or after 5 rounds.

## Report

Rounds run, model used, and each finding → `fixed` / `rejected` (one-line reason). Include
**Still open** or **Follow-ups** only for serious items that genuinely need the user's
attention (unresolved high-impact disagreement, product/boundary call, serious pre-existing
bug, or leftovers at the 5-round cap). Leave fixes uncommitted.
