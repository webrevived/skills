# WebRevived Skills

Agent skills we use at [WebRevived](https://webrevived.com) — building web apps, mobile
apps, design, and infrastructure for startups and SMEs. Open to anyone.

A skill is a portable set of instructions that a coding agent loads on demand. These are
the conventions and workflows we'd otherwise re-explain to an agent on every project.
They work with Claude Code, Codex, Cursor, OpenCode, and ~70 other agents via the
[`skills` CLI](https://github.com/vercel-labs/skills).

## Install

```bash
# Pick from a list
npx skills add webrevived/skills

# A specific skill, globally, for Claude Code
npx skills add webrevived/skills --skill <name> -g -a claude-code

# Everything
npx skills add webrevived/skills --all
```

Project installs go to `./.claude/skills/` (or your agent's equivalent); `-g` installs to
your home directory instead. `npx skills update` pulls the latest versions.

## Skills

| Skill | Category | What it does | Invoke |
| ----- | -------- | ------------ | ------ |
| [agy-advisor](./skills/productivity/agy-advisor/SKILL.md) | Productivity | Gets an adversarial second opinion on a plan or decision from the `agy` CLI (Gemini 4 Neon), then weighs it and reports what to change. Runs only on explicit request or from an orchestrating skill. | Ask for it ("get agy's opinion on this plan"), or Claude Code/Cursor: `/agy-advisor`; Codex: `$agy-advisor` |
| [agy-loop](./skills/engineering/agy-loop/SKILL.md) | Engineering | Reviews uncommitted changes (or `--base <ref>` → working tree) with the `agy` CLI (Gemini 4 Neon), fixes valid findings, and runs focused re-reviews until clean; `--auto` for unattended runs. Runs only on explicit request or from an orchestrating skill. | Ask for it ("run an agy loop"), or Claude Code/Cursor: `/agy-loop`; Codex: `$agy-loop` |
| [build-plan](./skills/engineering/build-plan/SKILL.md) | Engineering | Builds, verifies, and commits each remaining phase of a `write-plan` plan unattended. Uses `agy-loop` per phase, `codex-loop` for cross-phase review, and `agy-advisor` to break ties. Never pushes. | Claude Code: `/build-plan <plan-path>`; Codex: `$build-plan <plan-path>` |
| [clickup-review](./skills/productivity/clickup-review/SKILL.md) | Productivity | Checks a ClickUp task against the project, flags scope gaps, and recommends one approach for approval before coding. | Manual only. Claude Code/Cursor `/clickup-review` or Codex `$clickup-review`, followed by the task text, link, or ID |
| [codex-advisor](./skills/productivity/codex-advisor/SKILL.md) | Productivity | Gets an adversarial second opinion on a plan or decision from the `codex` CLI (GPT-6.3 Astra), then weighs it and reports what to change. Runs only on explicit request or from an orchestrating skill. | Ask for it ("get codex's opinion on this plan"), or Claude Code/Cursor: `/codex-advisor`; Codex: `$codex-advisor` |
| [codex-loop](./skills/engineering/codex-loop/SKILL.md) | Engineering | Reviews an immutable snapshot of uncommitted changes (or `--base <ref>` → working tree), fixes valid findings, and verifies them in bounded rounds. Defaults to `gpt-6.3-astra` and selects `gpt-6.2-sol` only for small, low-stakes changes. Use `--model` to override or `--auto` for unattended runs. Runs only on explicit request or from an orchestrating skill. | Ask for it ("run a codex loop"), or Claude Code/Cursor: `/codex-loop`; Codex: `$codex-loop` |
| [council](./skills/productivity/council/SKILL.md) | Productivity | Runs parallel adversarial reviews of a plan or decision with Codex (GPT-6.3 Astra) and `agy` (Gemini 4 Neon), verifies every point, and reports what to change. | Claude Code/Cursor: `/council`; Codex: `$council` |
| [figma-build](./skills/design/figma-build/SKILL.md) | Design | Implements a component or page from Figma with judgement: maps raw values to tokens, fills missing states, and asks about unbuilt features or unclear design issues instead of copying them. | Claude Code/Cursor: `/figma-build`; Codex: `$figma-build` |
| [grill-me](./skills/productivity/grill-me/SKILL.md) | Productivity | Stress-tests a plan or design through relentless, one-at-a-time questioning. | Claude Code/Cursor: `/grill-me`; Codex: `$grill-me` |
| [merge-worktree](./skills/engineering/merge-worktree/SKILL.md) | Engineering | Merges a worktree's branch into the branch it came from (fast-forward or merge commit, no push), asks only on product-decision conflicts, then removes the worktree and branch. | Claude Code/Cursor: `/merge-worktree`; Codex: `$merge-worktree` |
| [write-plan](./skills/productivity/write-plan/SKILL.md) | Productivity | Writes phased implementation plans sized to one AI coding-agent session per phase, with per-phase Verify steps and upfront "Needs from user" items; hands off to `build-plan`. | Claude Code/Cursor: `/write-plan`; Codex: `$write-plan` |

## Contributing

Skills live at `skills/<category>/<skill-name>/SKILL.md`. Scaffold one with
`npx skills init <name>`, write the instructions, and open a PR. See
[AGENTS.md](./AGENTS.md) for the `engineering`, `design`, and `productivity` category
definitions, layout, and authoring conventions.

Test locally before opening a PR:

```bash
npx skills add /path/to/this/repo --skill <name>
```

Issues and PRs welcome, including from outside WebRevived.
