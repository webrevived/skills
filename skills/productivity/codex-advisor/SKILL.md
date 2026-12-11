---
name: codex-advisor
description: Get an adversarial second opinion on a plan, design, or decision from the Codex CLI (GPT-6.3 Astra). Use only when the user explicitly asks for it (e.g. "ask codex-advisor", "get codex's opinion on this plan", "have codex poke holes in this"), or when an orchestrating skill instructs it — never on your own initiative.
argument-hint: '[what to review, e.g. "the plan we discussed"]'
---

**Run this only when the user or an orchestrating skill explicitly asks for Codex's opinion. Never start it on your own.**

Use the `codex` CLI as an adversarial advisor on whatever the user points at — usually a
plan from this conversation.

## 1. Brief Codex

Codex has none of this conversation. Make a temp dir `$OUT` and write a self-contained
brief to `$BRIEF_FILE` inside it:

- The plan or decision in full, not a summary of it.
- The goal, constraints, and decisions the user has already made.
- Relevant files and paths in the repo.
- Anything the user asked Codex to focus on.

Leave out your own doubts about the plan; let Codex find problems independently.

Ask Codex to attack it: find what's wrong, missing, risky, overcomplicated, or built on a
false assumption, and propose a better alternative where one exists. Tell it to rank its
concerns by impact and not to edit any files.

Also tell it to verify the plan's core claims and assumptions — about this codebase,
libraries, APIs, and platform behavior — against the actual code and docs, not the brief,
and to call out any that are false and what would break.

## 2. Run Codex

From the repo root:

```bash
codex exec -m gpt-6.3-astra -c model_reasoning_effort="high" -s read-only \
  -o "$OUT/codex.md" - < "$BRIEF_FILE" > "$OUT/codex.log" 2>&1
```

- Read Codex's review from `$OUT/codex.md` and the `session id:` line from `$OUT/codex.log`.
- If `codex exec` exits non-zero or `$OUT/codex.md` is empty, inspect `$OUT/codex.log`
  and report the failure — don't retry with extra flags.
- `-s read-only` lets Codex inspect the repo while blocking edits; ignore the
  non-interactive approval warning in `codex.log` unless a needed command actually fails.
- Don't pass `--ephemeral` (it prevents resuming the session for follow-ups) or extra flags.
- A run takes minutes. Give it a long timeout or run it in the background and wait.
- Use a different model or reasoning effort only if the user names one.

## 3. Report

Weigh each point yourself — don't relay Codex uncritically. Tell the user what you agree
with and would change in the plan, what you disagree with and why, and anything that
needs their decision. Don't change the plan until the user agrees.

For follow-up questions to Codex, resume the same session with the same model and
reasoning effort as the original run (don't pass `-s`; `resume` inherits `read-only`
from the original session):

```bash
codex exec resume "$SESSION_ID" -m gpt-6.3-astra -c model_reasoning_effort="high" \
  -o "$OUT/followup.md" "<question>" > "$OUT/followup.log" 2>&1
```
