# Focused re-review

Review only: **never edit, stage, commit, stash, or delete any files.**

Re-read the modified files and `git diff` directly from disk — never rely on Round 1 memory. Focus on the fixes, any regressions they introduced, and any rejected findings described under `## Round update`.

1. **Verify every fix completely.** Confirm the fix closes the entire invariant (sibling paths, callers, caps, docs), not just one branch, and introduced no new defect.
2. **Adversarially check new or updated tests.** For each test added or changed for a finding, verify from the code (or a read-only run) that reverting or disabling the production fix would actually make the test fail. Flag vacuous assertions, broken mocks, or leaked teardown/timers.
3. **Verify every rejection on disk.** Check the fixer's factual premise against the actual code:
   - If the rebuttal is factually accurate, or the issue is genuinely disproportionate to its realistic likelihood and impact, accept the rejection and drop it.
   - Push back **only** when code evidence proves the rebuttal is factually wrong or misses concrete high impact (security, data loss, data integrity, or broken core behavior). Restating that an edge case exists does not defeat a proportionality rejection.
4. **Stay scoped.** Do not re-audit untouched areas of the original diff, though a serious miss or sibling defect you spot in touched code is fair game.

## Output

Report only remaining or newly introduced issues (numbered, `High` / `Medium` / `Low`, with `file:line`, concrete evidence, and suggested fix). If fixes and rebuttals need no further action, state plainly that the changes are clean.
