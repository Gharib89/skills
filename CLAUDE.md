Claude sessions wrote most of this codebase, and agents file and triage its
tickets. Treat existing structure as earlier agent work, not as a human's design
to preserve: when your change would add a second copy of existing logic,
consolidate it in the same diff and name it in the PR body. A ticket's premise
and proposed wording are an agent's claims to measure; its acceptance criteria
still bound the diff. Design forks go to the owner.

## Agent skills

### Issue tracker

Issues are tracked as GitHub Issues via the `gh` CLI. See
`docs/agents/issue-tracker.md`.

### Triage labels

Default vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`,
`ready-for-human`, `wontfix`, plus at most one Kind, one Size and one Priority
dimension label per issue. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root. See
`docs/agents/domain.md`.

### Ship

`/ship-run` drives one issue to a merge-ready PR. This repo's ship profile:
`docs/agents/ship.md`. Without that file ship refuses: run `/setup-skills`.

`skills-lock.json` is the skill inventory: one entry per installed skill, its
`source` saying where the skill lives. A `source: "."` entry is a skill this
repo writes: its source is `skills/<name>/`, and `.claude/skills/<name>/` is its
derived copy, refreshed from it. Every other entry is installed from the
upstream its `source` names, at the lock's `ref`, and lives only under
`.claude/skills/`. The `hyperframes` and `hyperframes-cli` entries
(`heygen-com/hyperframes`) are maintainer aids for building explainer-video
components; `creative-video` composes `hyperframes` and `media-use` from the
same upstream at the same ref. Adding a skill this repo writes touches the
sites in the checklist under `## Adding a skill this repo writes` in
`docs/contributing/standards/release.md`. Refresh at project scope, without
`-g`; ship's refresh chains its preflight, so a profile the refreshed ship no
longer reads is reported now, not on the next `/ship-run`:

```sh
npx skills@1.8.1 add . --skill ship-run --skill cloud-ship --skill setup-skills --skill update-skills --skill setup-harness --skill grill-with-artifact --skill drive-session --skill setup-project --skill explainer-video --skill retro-run --skill creative-video --skill super-agent --agent claude-code codex -y \
  && .claude/skills/ship-run/scripts/preflight.sh none
```

The `codex` agent installs each skill where Codex reads it, `.agents/skills/`,
a tracked link to `.claude/skills/`: commit only `.claude/skills/`. On Codex,
ship-run's merge-form guard is the hook in `.codex/hooks.json`, and it fires
only after you trust it with Codex's `/hooks`; without that, ship's canary
stops the run with `guard not live`.

**A change to `skills/<name>/` is not finished until the refresh line has run
and both trees are in the same commit.** `.claude/skills/` is the copy a session
here executes, unless a personal skill of the same name in `~/.claude/skills/`
shadows it (a personal skill wins over a project skill); the run then exercises
that personal copy, whatever this tree holds. Otherwise an unrefreshed change
means the run is exercising the previous version. Run the refresh at the
end of the implementation phase, before the self-review: the run's remaining
phases then invoke the new mechanics. Changed `SKILL.md` prose does not take
effect in the run, because the run loaded it at its start. Ship's own prose is
proven by the `ship-live-run` Verification in `docs/agents/ship.md`, which
drives the worktree's Ship on a fixture repo; any other skill's prose is proven
by its next run.

### Harness

`scripts/check.sh` is this repo's check entry point, with rungs `edit
<file>...`, `turn` and `full`: its header says what each runs and what it
prints. Hooks in `.claude/settings.json` run `edit` after every Edit or Write
and `turn` at every stop, and the pre-commit runner is the commit rung. A silent
hook is normal: run `edit` or `turn` by hand only where no hook checks the
change (under an agent other than Claude Code, say). Silence is no proof of a
pass, so never report it as one: it means the rung passed, had nothing to check,
or hit what the agent is not told (unavailable, over budget or still failing).
Harness profile: `docs/agents/harness.md`. Re-run `/setup-harness` after adding
a stack, a member or a tool. Ship's gate,
`scripts/local-gate.sh`, runs `secrets` and `version-lines`, which need a base
ref, and part of `runner` and `contract`, and leaves every `full` check
`deferred-to-ci` unless its part failed: CI's `check-full` workflow runs `full`
on the PR head, split into a static job and test shards. Ship's phase 5 runs
that gate inline. In Ship or outside it, leave `full` to CI: before a push, run
only the tests the diff selects, by the selectors in
`docs/contributing/standards/gates.md`. Two skills keep their own local `full`:
`/update-skills` step 9, also when a Ship run follows it by hand, and
`/setup-harness`, which proves the entry point itself.
