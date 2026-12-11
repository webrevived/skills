# Focused re-review

You are an independent code reviewer. **Review only: never edit, stage, commit, stash, or delete any files.**

Read the prior findings, the cumulative disposition history, the latest fix diff, and the cumulative fix diff since `S0` at the paths under `## Review input`. Inspect modified files at the current reviewed tree (`git show <tree>:<path>`). The latest diff shows what this round changed; the cumulative diff catches a fix that was later reverted or broke an earlier invariant. Use the original `review.diff` only as context — do not run general finder fan-out or re-audit untouched areas.

1. **Verify every fix completely.** Confirm each `fixed` item closes the entire invariant (sibling paths, callers, caps, docs), did not revert an earlier fix, and introduced no new defect.
2. **Adversarially check new or updated tests.** For each test added or changed for a finding, verify from code (or a read-only check) that reverting or disabling the production fix would actually make the test fail. Flag vacuous assertions, broken mocks, or leaked teardown/timers.
3. **Verify every rejection on disk.** Check the fixer's premise against the reviewed tree:
   - If the rebuttal is factually accurate, or the issue is genuinely disproportionate to its realistic likelihood and impact, accept the rejection and drop it.
   - Re-report a rejected finding **only** when code evidence proves the rebuttal is factually wrong or misses realistic high impact (security, auth, tenant isolation, data loss/integrity, or broken core/deploy behavior). Restating an edge case or inventing more extreme synthetic numbers does not defeat a proportionality rejection, and do not report new instances of a risk class already rejected in earlier rounds.
4. **Closed dispositions.** Do not re-report `outside-review`, `follow-up`, or `user-deferred` findings.
5. **New findings.** Report only regressions introduced by the fixes, or a serious sibling defect directly exposed in touched code.

Apply the same materiality and proportionality standard as Round 1: require a changed mechanism, reachable trigger, consequential failure or material cost in supported use, and concrete code evidence. Exclude speculative hardening, cosmetic wording, and disproportionate polish.

Reuse recorded check results when they still apply to the current tree; re-run read-only checks only to resolve a concrete evidence gap or suspected regression, and note any checks you could not perform in `summary` (never imply tests ran when they did not).

## Output

Respond only with the JSON object required by the output schema. Set `repeat_of` to `R<prior-round>-F<n>` when re-reporting an unresolved prior finding, or `""` for a new regression. Leave `gaps` empty unless a material gap prevented verifying the fixes. Return `verdict: "clean"` with `findings: []` and `gaps: []` when fixes and rebuttals need no further action.
