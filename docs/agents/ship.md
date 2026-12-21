# Ship profile

Schema: 5

Every repo-specific fact `/ship-run` needs, one section per axis. Vocabulary: [GLOSSARY.md](../../GLOSSARY.md).

This repo is both the **source** of the shared skills and a **consumer** of them: `skills/<name>/` is the source of truth and `.claude/skills/<name>/` is the derived copy that actually runs. A change to a skill is not shipped until both carry it.

## Host

Host: github

## Worktree

Carry: None.
Bootstrap: None.

Nothing here is gitignored. The mechanics are bash; the gate needs `gitleaks` on PATH for its `secrets` gate, and the hooks need every tool `scripts/check.sh` runs (`shellcheck`, `actionlint`, `zizmor`, Prettier, `prek`), which the harness cloud setup, `.claude/hooks/cloud-setup.sh`, installs in a cloud session; in a local session, the Cloud lane's bootstrap run with `--local` (`scripts/cloud-ship-bootstrap.sh --local`) installs them all, gitleaks included.

## Local gate

Location: scripts/local-gate.sh
Small node: the path of the changed script, e.g. `skills/ship-run/scripts/merge.sh`; for a `docs`-class change, the path of the changed document, e.g. `skills/ship-run/SKILL.md`
Tripwires: None.

Two CI legs report on a PR head: `bump-guard` reads the PR title and body rather than the diff, and `check-full` runs `scripts/check.sh full` on the head. The repo is public, so CI minutes cost nothing, and this script runs only what CI cannot or must not: `secrets` over the base range, so a secret is caught before the push, and `version-lines`, which needs the base `check-full` lacks. Every check `full` would report (its `runner`, a `TURN_ROWS` member's `typecheck:` and `tests:` checks, and each `FULL_ROWS` row: `tests`, `derived-copies`, the prose checks, `contract`) is a gate of the same name, `deferred-to-ci` and unrun, its names read from `check.sh`'s configuration block so they cannot drift. Ship's clean gate admits a `deferred-to-ci` gate only while every CI check on the head is green. No `full` check needs this machine. The small lane is the same gate, `secrets` and `version-lines` with the rest deferred, so the recorded node is only what the run records.

Gate notes (the test catalog, `prose-budget`, `version-lines`, `stray-files`, `self-contained`, `contract`, `derived-copies`, the local gate's stderr reports): [ship-gates.md](ship-gates.md). Read it when a gate fails or a new test or check needs placing; a run needs nothing in it at start.

## CI

Legs: bump-guard: the PR title is a Conventional Commit of a type the release run reads, and a title implying a major bump carries the `major` label; the PR body carries every `##` heading of the PR template; its `## Change outline` holds a `diff` fence or a `Shape: none, mechanical (` line, the first `diff` fence is at most 15 lines, each root line in it carries a file path, and each call node one level under a root is a word of that root's file; a diff that changes a skill's `description`, or a mechanic's usage line or `stdout:` header under a non-`feat` title, carries a `Grade:` line under `## Special things to note`; a `fix`-titled PR touching `skills/` or `docs/agents/` carries a `Fix scope:` line naming `procedure` or `domain`
Legs: check-full: `scripts/check.sh full` exits 0 on the PR head
No-checks legal: no, neither leg is path-filtered and both report on every PR
Push policy: Default.

Each leg's triggers, what a red run means, and the two workflows that are not legs are in [ship-gates.md](ship-gates.md): a red `check-full` is a failing test or check on the head, fixed on the branch; `bump-guard` adds the rule for a breaking change (titled `feat(<skill>):` while 0.x, the `major` label asked for at the merge gate).

## Reviewers

Self-review cap: 3

### claude

Login: claude[bot]
Trigger: on-request
Request: comment @claude
Workflow: .github/workflows/claude-review.yml
Cap: 2
Resolve: resolve-thread
Gating: no
Fallback-for: codex
Instructions: .github/copilot-instructions.md

Claude Code on GitHub Actions. `codex` below is the primary reviewer and this is its fallback, capped at two rounds: driven only when `codex` exits `not reviewed`, is capped with findings, or stops `not landed`; on any other run it reports `not invoked: codex reviewed` and costs nothing. Each round is one formal review whose per-file findings are inline threads, resolved with `resolve-thread`; a finding that names no file stays on the review body and is answered with `comment-pr`, which leaves nothing to resolve. Why `Login:` is the app's, and how a round that dies or is cancelled reads: [ship-reviewers.md](ship-reviewers.md#claude).

### codex

Login: chatgpt-codex-connector[bot]
Trigger: on-request
Request: comment @codex review
Workflow: native codex
Cap: 1
Resolve: resolve-thread
Gating: no
Fallback-for: None.
Quota-check: .claude/skills/super-agent/scripts/review-check.sh
Instructions: AGENTS.md

Native Codex code review through the ChatGPT Codex Connector GitHub app, on the maintainer's ChatGPT subscription: no API key, no workflow. The primary reviewer, requested first on every reviewed run its `Quota-check:` passes, capped at one round; `claude` above is its fallback. It is primary as weekly Codex quota goes partly unused ([#1323](https://github.com/Gharib89/skills/issues/1323), a trial, terms there). Codex reads the `## Code Review Rules` section of the root `AGENTS.md`. Round answers, setup, disabling and probe evidence: [ship-reviewers.md](ship-reviewers.md#codex).

## Coding standards

docs/contributing/coding-standards.md

## Verification

### github-mechanics

Proves: a changed generic mechanic or the GitHub adapter performs its host call against a real issue, PR, thread or merge.
Applies when: the change touches `skills/ship-run/scripts/`, on any path the GitHub adapter reaches.
Run: drive the changed mechanic by hand against a scratch issue on this repo, the way issues #30 and #31 were used, then `manage-issue <n> close` to close the scratch issue after. Where the change reaches the PR body, the body write is proven at phase 3 on a scratch fixture PR: from a clone of `Gharib89/ship-fixture`, push a one-commit branch, open a PR whose body carries a closing reference, a `## Review` section and the attribution footer, run the worktree's `update-pr-body <pr> --section Review` and `--preamble` writes from that clone, read each back with `read-pr`, then close the PR unmerged and delete its branch. In that case, what only the run's own PR proves is recorded `owed` at phase 3 and settled at the phase-7 exit: that its footer survived the `--section Review` write and, where the change reaches the preamble, that its closing reference survived an `update-pr-body <pr> --preamble` write, each read back with `read-pr`. The thread-reply path is driven against a thread the reviewer opened on the run's own PR; the reviewer opens it and ship does not, so a PR carrying none when the reviewers exit leaves that path unexercised. At phase 3 no thread can exist yet: the paths that ran give the result, or, where this is the only path, `unexercised`; when a thread lands in phase 7, drive the path, then `run-file ran` and `close 3 --result` again. Where an issue asks for a scratch review thread instead, creating and deleting it with `gh api` is verification setup done by hand, the way the scratch issue is, and not a Ship defect: no mechanic creates or deletes a review comment, by design. The verification then takes the result of the paths that did run, and its what-ran note on the merge summary's `Verification` item names the unexercised one for the human to weigh. Where the thread-reply path is the **only** path the change touches, a threadless PR leaves no path to take a result from, and the verification's result is `unexercised`.
Needs: `gh` signed in with push permission on `Gharib89/skills` and, where the change reaches the PR body, on `Gharib89/ship-fixture`.
Without it: hand-off
Also proven by CI: None.
Claims to probe: the REST response shapes and api-versions the adapter reads, and whether the call is one GitHub still serves.

### ado-mechanics

Proves: a changed Azure DevOps adapter performs its host call against a real work item, PR, thread or completion.
Applies when: the change touches `skills/ship-run/scripts/host/ado.sh`.
Run: drive the changed mechanic by hand against the lab at `https://dev.azure.com/ITworxSTG`, project `Agentic_Engineering`, repo `ship-lab`, from a scratch checkout whose origin is that repo, carrying a scratch profile whose reviewer blocks name the maintainer's own Azure DevOps identity. The fixture is an active PR there (PR 3) reviewed by that identity. A scratch round opened on that PR is dispositioned with `resolve-thread` and left in place: the lab PR is a shared fixture whose resolved rounds accumulate, and no mechanic removes them. A later verification picks its own round out of `all[]` by `submitted_at`, then reads it whole: `poll-pr <pr> --reviewer <name> --since <iso>` reports a round at or after that time as `landed_by: since`, and `poll-pr <pr> --brief --full <id>` lifts the round clip on that row alone.
Needs: `az login` with Entra (the PAT path has known gaps, issue #29) plus the `azure-devops` extension.
Without it: blocked
Also proven by CI: None.
Claims to probe: the api-version each call pins, and the work-item type and closed state the lab's tracker template declares.

### herdr-live

Proves: drive-session's scripts read a real Herdr's states and sequence numbers the way the fake in `tests/herdr-fake.sh` assumes.
Applies when: the change touches `skills/drive-session/scripts/`.
Run: from a session inside Herdr or one a Herdr server answers, `spawn` two sessions on a cheap model (`--model haiku`) into one scratch roster, `--cwd` a folder Claude Code trusts: one prompted to ask a question with the AskUserQuestion tool, which must reach `blocked`, and one given a short task, which must reach `done`. Confirm `watch` reports each once, never on the previous turn's `done`, and moves on after `read`; answer the dialog with `answer <name> --roster <file> --keys`, confirm the next `watch` reports that session's new turn, and once the short task is `done`, send it `answer --text /rename <x>` and confirm it exits 1 with `code` `agent_prompt_stalled`, then close the two tabs with `herdr tab close`.
Needs: `HERDR_ENV=1` or a Herdr server answering `herdr workspace list`, herdr 0.9.3 or newer, and `claude` on PATH.
Without it: hand-off
Also proven by CI: None.
Claims to probe: that a permission dialog, not only a question dialog, reads `blocked` (it did on herdr 0.9.3, with `--permission-mode default`); that `agent get` on a closed tab's agent, or one whose claude exited with its pane open, answers `agent_not_found`; that a blocked agent's `visible` screen shows the dialog where a 120-line `recent-unwrapped` read is refused with `agent_not_idle`; that `agent prompt --wait` answers `agent_prompt_stalled` after 5 s for text that starts no turn, from `done`; and that focusing a tab turns `done` into `idle` without moving `state_change_seq` (all measured on herdr 0.9.3), so a glance at a tab wakes no `watch`.

### ship-live-run

Proves: each path in `scripts/live-run-ship.sh`'s header ends where it says: seven run Ship's prose through a real model (a plain issue to the merge gate, early stops, an unanswered gate held, a run compacted in-process mid-run, `no-issue`), three run its mechanics; `stranger-thread` (a rework after a non-writer's thread) and `audit` run by name only.
Applies when: the change touches `skills/ship-run/SKILL.md` or `skills/ship-run/reference/`.
Run: `git -C <worktree> worktree add --detach <scratch>/verify/live-run-judge origin/HEAD`, then `<scratch>/verify/live-run-judge/scripts/live-run-ship.sh <worktree>`, then `git -C <worktree> worktree remove <scratch>/verify/live-run-judge` whatever the driver exits: the driver and its checks come from the default branch, in an attended worktree and an unattended clone alike, so a change under test cannot change its own judge. The `result` field of its JSON line is the result word; a failed `worktree add`, or a `result` of `unavailable`, is a `Needs:` failure, so take `Without it:`. Non-empty `retried` lines go in the `Verification` item's what-ran note. `LIVE_RUN_PATHS` narrows the run to some paths (comma-separated) when only one is under test. `LIVE_RUN_RUNTIME` is `claude` (default) or `codex`, each owing the same result word; `compaction`, `stranger-thread` and `audit` are `claude` only.
The JSON line also carries each run's usage, parent and child agents alike, and `per_path`, each path's cost and tokens summed over its attempts, and on `codex` the auto-review verdicts (`approvals`, `refused`), each defined in the driver's header. Three repetitions per scenario are an engineering screen, not a statistical comparison: read a delta inside the run-to-run range as no measurable difference.
Needs: `gh` and the runtime (`claude`, or `codex` with credits) signed in, and `Gharib89/ship-fixture` reachable with its `main` at its `seed` tag.
Without it: hand-off
Also proven by CI: None.
Claims to probe: that `claude -p` reports a hit `--max-budget-usd` cap as a nonzero exit with `subtype` `error_max_budget_usd` (it did on 2026-10-12).
Paths: skills/ship-run/SKILL.md, skills/ship-run/reference/**

### real-render

Proves: the composer's frame grid holds under real HyperFrames: the render's frame count equals the composer's, two renders match frame for frame, and two stream-copy-joined halves and a three-section fixture have the whole's frame count.
Applies when: the change touches a file in `Paths:`.
Run: first, a slice adding scenes extends the fixture in `maintainer/real-render-fixture.mjs`; then `node skills/explainer-video/maintainer/real-render.mjs` after `node skills/explainer-video/scripts/setup.mjs install` has installed the worktree's lock (a new pin is a new cache). Outside `tests/run.sh` (it needs real Chrome). Exit 0 is `pass`, 1 `fail`, 2 a missing tool row.
Needs: the `npm-packages` and `chrome` rows installed, and `ffmpeg`.
Without it: hand-off
Also proven by CI: None.
Claims to probe: that HyperFrames renders `ceil(duration * fps)` frames and has no frame-range flag (both held on 0.8.169, 2026-10-19).
Paths: skills/explainer-video/scripts/render/**, skills/explainer-video/scripts/gates/**, skills/explainer-video/scripts/lib/**, skills/explainer-video/maintainer/**, skills/explainer-video/package*.json

### creative-real-render

Proves: on real HyperFrames, via creative-video's stages: the MP4 has the grid's frame count, three renders match frame for frame, joined chapters sum their frames, a mark each, and the gates (determinism, layout, caption band, anchors, script errors, must and avoid, joins, sounds) fail a bad fixture, pass its twin, and a sound created by a scene script, or by a kit script loaded by `src`, is in the mix at its `data-start`.
Applies when: the change touches a file in `Paths:`.
Run: `node skills/creative-video/maintainer/real-render.mjs` after `node skills/creative-video/scripts/setup.mjs install` has installed the worktree's lock (a new pin is a new cache). Outside `tests/run.sh` (it needs real Chrome). Exit 0 is `pass`, 1 `fail`, 2 a missing tool row.
Needs: the `npm-packages` and `chrome` rows installed, and `ffmpeg`.
Without it: hand-off
Also proven by CI: None.
Claims to probe: that HyperFrames renders `ceil(duration * fps)` frames, absorbing an overshoot of 1e-5 frame but not 1e-3 (held on 0.8.206, 2026-10-27).
Paths: skills/creative-video/scripts/render/**, skills/creative-video/scripts/gates/**, skills/creative-video/scripts/lib/**, skills/creative-video/maintainer/**, skills/creative-video/package*.json

## Versioning and changelog

Tooling: semantic-release
Reads: the squash subject's Conventional-Commit type, one configuration per skill under `.release/`; it writes `metadata.version` in that skill's `SKILL.md` and its section of `skills/<name>/CHANGELOG.md`
In-PR requirement: the PR title is a Conventional Commit, of a type the release run reads, whose type is the public-surface grade from [release.md](../contributing/standards/release.md), because the squash subject is what the release run reads; a change to what `ship-run` expects of a profile still bumps `metadata.profile-schema` by hand and adds the matching `## Schema N` entry to `skills/setup-skills/profile-schema.md`
Subject constraints: conventional-commit prefix, scoped to the skill where the change is a skill's, e.g. `fix(ship-run):`, and to the area otherwise, e.g. `feat(ci):`. The scope is for a human reading the log: `path_filters` in `.release/*.toml` route a commit to a skill by the paths it touched, and `bump-guard` accepts a scopeless subject, so it is the type that decides the bump and the type is graded first

Why the release run owns the version line and the title is load-bearing: [ship-versioning.md](ship-versioning.md). Read it for a title or version question; a run needs nothing in it at start.

## PR

Template: .github/pull_request_template.md
Body-check: scripts/check-pr-body.sh
Merge: on-clean-gate
Merge-gate ruler: super-agent

## Public surface

Everything a consumer repo depends on, all of it under `skills/`:

- each skill's name, `description` and `argument-hint`, which decide when an agent reaches it
- `ship-run`'s flags and its stop-reason vocabulary
- every generic mechanic's CLI signature and the shape of the JSON it prints
- the local-gate contract: the flags, the gate statuses, the verdict
- the ship profile's fourteen headings, their `Label:` lines, and the schema number
- the `### Ship` CLAUDE.md block `setup-skills` writes
- the `setup-skills` templates, which land verbatim in consumer repos
- each skill's `retired-terms.md` table (version, term, replacement or `None.`), which `update-skills`' plan reads
- `ship-run`'s `metadata.composes` line: the set of skills a consumer must have installed, each at its pinned ref, for a run to pass preflight

## Triage

File as an issue labelled `needs-triage`.

This repo is Ship's own source, so a run here is already in the source repo and a **Ship defect** met during the run is an adjacent find: it takes phase 2's dispositions, through `file-issue` and its candidate check, and is still named on the merge summary's `Ship defects` item. It takes no source-repo draft under ADR 0004, because the repo the run is in is the source repo.

## Docs sync

Targets: GLOSSARY.md, docs/adr/, docs/agents/, skills/setup-skills/profile-schema.md, .out-of-scope/
Agent-facing: all of them, plus skills/, .claude/skills/ and docs/contributing/

A diff touching nothing on the `Agent-facing:` line, such as a `.github/` workflow edit, takes no `writing-for-agents` pass.

## Current docs

Sources: context7
Pinned: None.

The skills CLI is pinned to one version, `npx skills@1.8.1`, in every line this repo writes or prints (changelogs and ADRs, which record past lines, aside), because its behaviour is load-bearing: it decides what a derived copy is and what `skills-lock.json` records, and another version writes another lock format. `scripts/skills-cli-check.sh` holds the lines and the lock to that pin. Check the CLI's `--help` rather than assuming a flag.

## Cloud lane

PR cap: 3
Sandbox merge: no
Bootstrap: scripts/cloud-ship-bootstrap.sh

`Bootstrap:` runs in any cloud sandbox, attended or unattended: `prepare` runs it after `tooling --install` at the start of every run there and of any `--unattended` run, local included, so an attended `/ship-run` from a cloud session gets the same tools a fire does. `PR cap:` is the fire's alone, read only by the unattended lane before it selects. `Sandbox merge:` is `yes` or `no`, `no` where the line is absent: `merge` reads it, and in a cloud sandbox (`CLAUDE_CODE_REMOTE=true`, attended or unattended) it refuses `cloud-sandbox` unless it says `yes`, so a cloud session posts the summary and a human merges. A local `--unattended` run is not a sandbox and never reaches `merge`.

The sandbox image lacks `gitleaks`, and its proxy refuses a release-asset download. Without this bootstrap every cloud run stops `local gate unavailable: secrets`. The script runs the harness profile's `Setup:` (`.claude/hooks/cloud-setup.sh`, idempotent) and then apt-installs a missing `gitleaks`, so it is safe to rerun. It is a no-op outside a cloud session, so a local `--unattended` run needs `gitleaks` on PATH already. The `SessionStart` command in `.claude/settings.json` runs it silently, then calls `cloud-setup.sh` again, a fast no-op, to print `harness cloud setup: ok`.
