---
name: setup-project
description: >-
  Take a folder, whether empty, loose code with no git or already a repo, to a
  consumer repo ready for its first /ship-run: show the setup status, then follow
  setup-matt-pocock-skills, setup-harness and setup-skills in order, each in
  its first-run or re-run mode, and prove it with Ship's preflight. Run again
  to catch a repo up.
disable-model-invocation: true
metadata:
  version: 0.12.0
  composes: mattpocock/skills#f72828b1963140a33111a18bb3c4c64ebac305bc:setup-matt-pocock-skills
---

# setup-project

A **project setup** takes a folder, whether empty, loose code with no git or
already a repo, to a consumer ready for its first Ship run by following every
setup skill in order. It keeps no record of its own: what is done is read from
the files those skills write and from `skills-lock.json`, so running it again is
how a repo catches up, and a stopped run resumes at the first step not done.

Install it at user scope, because it must run in a repo that has no
project-scope skills yet; everything it installs goes in at project scope, where
the repo's derived copies are what runs:

```sh
npx skills@1.8.1 add Gharib89/skills --skill setup-project --agent claude-code -g -y
```

## The setup status

The **setup status** is one row per step, in this order, each read from what the
step leaves behind:

| Step | Reads |
|---|---|
| `tools` | git, jq, node and npx, the stack's own tool by its lockfile, and `gh` signed in (`az` on an Azure DevOps origin) |
| `repo-and-remote` | `.git`, an `origin` on GitHub or Azure DevOps, and a stack manifest where the repo has no commits |
| `installed-skills` | the chain set in `skills-lock.json`, from its source, and under `.claude/skills/` |
| `matts-setup` | `docs/agents/issue-tracker.md`, `triage-labels.md`, `domain.md` |
| `harness` | `docs/agents/harness.md`'s `Schema:` against setup-harness's |
| `ships-setup` | `docs/agents/ship.md`'s `Schema:` against ship's |
| `proof` | Ship's preflight, at the run's end only |

Each row reads `run` (what the step leaves is missing: its first run),
`re-run audit` (present but behind) or `done`, with the evidence it read. Matt's
docs carry no schema to compare, so `matts-setup` reads only `run` or `done`.
The **source repo** is `Gharib89/skills`, where these skills are written. The
**chain set** is what setup-skills needs before it runs: the source-repo skills
on step 5's first install line, `setup-matt-pocock-skills`, and every skill
those compose, each at its pinned ref. A source-repo skill is behind when its
version trails the source lock; a composed skill is behind when the lock records
it at another source or ref than its pin.

`scripts/setup-status.sh <root> [<source-lock>]` prints the rows, one JSON line
each, reaching no host. `scripts/source-lock.sh` fetches the source lock: the
source repo's `skills-lock.json` with each of its own skills' versions. Both
answer `--help`.

## Process

`S` below is this skill's `scripts/` directory, and every command runs from the
repo root. Write `S` out as the full path in each command: a shell variable does
not survive from one command to the next.

### 1. Version check

```sh
"$S/source-lock.sh" > "${TMPDIR:-/tmp}/setup-project-source-lock.json" \
  || rm -f "${TMPDIR:-/tmp}/setup-project-source-lock.json"
```

When it left no file, say why from its stderr, so versions go uncompared and no
extras are offered, and go on: `curl` or `jq` not installed joins step 5's
`tools`, and anything else means the source repo was unreachable. Otherwise
compare its `.skills["setup-project"].version` with this skill's own
`metadata.version`. When the source lock's is higher, print the install line
above for the owner to refresh this copy, and go on: the skills this run follows
are read fresh from project scope.

### 2. Clean tree

In a repo with commits, `git status --porcelain` must print nothing. Else stop
before any step: ask the owner to commit or set the changes aside, then rerun
`/setup-project`. Never stash for them: setup-project's writes must be the
whole diff.

### 3. Show the status, confirm once

```sh
"$S/setup-status.sh" . "${TMPDIR:-/tmp}/setup-project-source-lock.json"
```

Drop the second argument when step 1 left no file. An exit 2 naming `jq not
installed` reads as the `tools` row at `run` for `jq` alone: take step 5's
`tools` for it, then this step again. Show the rows as a table: step, state, and
the evidence that decided it. When the `repo-and-remote` evidence reads `no
origin remote`, interview the owner in the terminal, here and before the
confirm: the project's name (a repository slug of ASCII letters, digits, `-`,
`_` and `.`, with an `<org>/` prefix for an organization's repo, asked again
until it is one), a one-paragraph description, its visibility (`private`,
`public`, or `internal` for an organization's repo) and, where the evidence also
reads `no stack manifest` exactly, its stack (a row of the stack table in
`reference/new-folder.md`, or another), and nothing else. With an origin and
that evidence, ask the stack alone: `no stack manifest, history present` needs
no stack. Show the answers under the table. Under it, offer the **extras**: each
source-lock entry that step 5's install lines do not install, that is not
`setup-project` itself (it stays at user scope), and that this repo's
`skills-lock.json` does not hold yet, as opt-in choices beside an explicit "no
extras". Confirm the table, the answers and the extras once. Every followed
skill below still asks its own confirmations before it writes.

### 4. Where the writes land

This step needs a `.git` and an `origin`. Where the `repo-and-remote` row names
either missing, run step 5's `tools` and the first two pieces of its
`repo-and-remote` first, then this step, then the rest of step 5.

In a repo with no commits yet, the setup commits straight to `main`, and an
unborn branch of another name becomes `main` with `git symbolic-ref HEAD
refs/heads/main`. Where `git ls-remote --heads origin` prints a branch, the
remote already has history a new root commit cannot push onto: stop, naming its
default branch (the `refs/heads/<branch>` that `git ls-remote --symref origin
HEAD` prints), and have the owner bring it in with `git pull origin <branch>`,
first moving aside each file the folder shares with it, which the pull refuses
to overwrite, then rerun `/setup-project`. Files already in the folder join the
first commit, so show the owner `git status --short` before it and add to
`.gitignore` whatever they keep out. Push `main` after that commit, the
`repo-and-remote` step's, so the followed skills and Ship's mechanics find the
base on origin:

```sh
git push -u origin main && git remote set-head origin -a
```

In any other repo, switch to `chore/setup-project`, so all of setup-project's
writes land on one branch and one PR. Run `git fetch origin` first, then `git
remote set-head origin -a` where `origin/HEAD` is missing (a run stopped after
creating the remote); the base is `origin/HEAD`. With no `chore/setup-project`
locally or on origin, create it from the base. One that exists is an earlier
run's, checked out from origin when only origin has it, and is reused while it
holds the base (`git merge-base --is-ancestor origin/HEAD chore/setup-project`).
Otherwise stop, naming it for the owner: merge the base in while its PR is open,
or delete it locally and on origin when its PR was merged or closed, then rerun
`/setup-project`.

Either way, commit each step's writes before the next step starts, because
setup-harness requires a clean tree.

### 5. Each step, in order

Stop at the first step that stops, naming it and what the owner must do, then
rerun `/setup-project`; the next run resumes from the files. A row reading
`done` needs no action unless named below.

**Following a skill** means reading `.claude/skills/<name>/SKILL.md` from this
repo and carrying out its whole process here, in this session, as if it had
been invoked: its own references, gates and stops included, and a re-run audit
in full even when the row reads `done`, never a spot-check. These skills cannot
be started with the Skill tool, since each refuses model invocation, and none
is handed to another session.

- **`tools`**: when the row reads `run`, step 1 or step 3 named `curl` or `jq`
  not installed, or the interview chose a stack whose init tool (the stack table
  in `reference/new-folder.md`) is not on PATH, list each missing tool with the
  line that installs it and confirm once, then run the user-space lines, `curl`
  first, since the others need it. A line that needs sudo, or one for the
  owner's shell profile, is printed for the owner and never run:

  | Tool | User-space install | Printed for the owner |
  |---|---|---|
  | `uv` | `curl -LsSf https://astral.sh/uv/install.sh \| sh` | |
  | `bun` | `curl -fsSL https://bun.com/install \| bash` | |
  | `cargo` | `curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \| sh -s -- -y` | |
  | `dotnet` | `curl -sSL https://dot.net/v1/dotnet-install.sh \| bash /dev/stdin --channel LTS` | `export DOTNET_ROOT="$HOME/.dotnet" PATH="$PATH:$HOME/.dotnet"`, for their shell profile: the installer edits none |
  | any other | `brew install <formula>` where `brew` is on PATH | the system package manager's line, such as `sudo apt-get install -y <package>` |

  `<formula>` and `<package>` are the tool's package names there: `git`, `curl`,
  `jq` and `gh` in both; `node` from brew and `nodejs npm` from apt for `node`
  and `npx`; `go` from brew and `golang-go` from apt. `gh` or `az` signed out is
  the owner's to fix: print `! gh auth login` (`! az login` on Azure DevOps) for
  them to run in this session. Then re-run step 1's `source-lock.sh` and step
  3's `setup-status.sh`, plus `command -v <tool>` for the interview's init tool,
  and stop while either reads missing, naming what is left. A tool installed
  into a directory this shell's PATH lacks yet (`~/.bun/bin`, `~/.cargo/bin`,
  `~/.dotnet`) reads missing too: the owner opens a new terminal and reruns
  `/setup-project`.
- **`repo-and-remote`**: when the row reads `run` (a missing piece, or an
  origin that is neither GitHub nor Azure DevOps), read
  `reference/new-folder.md` and follow it, then commit; a row reading `done`
  needs no read.
- **`installed-skills` reading `run`**: run the install lines, then install the
  chosen extras.

  ```sh
  mkdir -p .claude/skills .agents && { [ -e .agents/skills ] || ln -s ../.claude/skills .agents/skills; } && [ "$(readlink .agents/skills)" = ../.claude/skills ]
  npx skills@1.8.1 add Gharib89/skills --skill ship-run --skill cloud-ship --skill setup-skills --skill update-skills --skill setup-harness --agent claude-code codex -y
  npx skills@1.8.1 add mattpocock/skills#f72828b1963140a33111a18bb3c4c64ebac305bc --skill setup-matt-pocock-skills --agent claude-code codex -y
  npx skills@1.8.1 add mattpocock/skills#58af1d77d729302e277e034758973e42561a63f8 --skill code-review --agent claude-code codex -y
  npx skills@1.8.1 add mattpocock/skills#a496f5513d4a4cf889bc48e189e579f4b0bdf6aa --skill codebase-design --agent claude-code codex -y
  npx skills@1.8.1 add mattpocock/skills#f3fc5632f401156837ee3872f14fe33ccf1024ea --skill tdd --agent claude-code codex -y
  npx skills@1.8.1 add mattpocock/skills#c55ee46073ed923f86ce59a5eb3b6d895095d1b7 --skill writing-for-agents --agent claude-code codex -y
  npx skills@1.8.1 add mattpocock/skills#d81f3a183412e71a5b1e84ca21bc1a35eea03a60 --skill triage --agent claude-code codex -y
  npx skills@1.8.1 add upstash/context7#9169e8b29fd744758e1fe2d3a2e826177b61b7a9 --skill find-docs --agent claude-code codex -y
  npx skills@1.8.1 add humanlayer/skills#ca7c8088db69e315a8b2deea43820270457f8f3c --skill show-me --agent claude-code codex -y
  ```

  When the block's first line fails, `.agents/skills` is a real folder: report
  it, and run no install line until the owner moves its skills into
  `.claude/skills` and removes it. Each extra installs at the ref the source
  lock records, after the block's first line has linked `.agents/skills`; this
  prints its line, `<name>` being the extra:

  ```sh
  jq -r --arg k "<name>" '.skills[$k] | "npx skills@1.8.1 add \(.source)\(if .ref then "#" + .ref else "" end) --skill \($k) --agent claude-code codex -y"' "${TMPDIR:-/tmp}/setup-project-source-lock.json"
  ```

- **`installed-skills` reading `re-run audit`**: switch back to the default
  branch, deleting `chore/setup-project` when it holds no commits beyond it,
  then follow update-skills, which opens its own branch and PR, and stop: the
  owner merges the refresh, and the next run's steps read the refreshed copies.
  Extras wait for that run.
- **`installed-skills` reading `done`**: install the chosen extras only.
- **`matts-setup`, `harness`, `ships-setup`**: follow
  `setup-matt-pocock-skills`, `setup-harness` and `setup-skills` in turn, every
  row state included: a `run` row takes the skill's first run, any other its
  re-run audit, which proposes only what is missing or behind. Each skill
  chooses its mode from the same profile its row read.

### 6. Proof

Re-run step 3's `setup-status.sh`, then:

```sh
.claude/skills/ship-run/scripts/preflight.sh none
```

The setup is done only when every row but `proof` reads `done` and preflight
answers `ok: true`; the `proof` row is then done. Otherwise report the rows and
reasons that are not, which the next run takes up.

In a repo that had no commits, push `main`. On
`chore/setup-project` with commits beyond the default branch, open its PR
through Ship's mechanics, which push the branch first and, when an earlier run
already opened its PR, return that one. `open-pr.sh` prints a `create` command
where no PR is open yet; `<create>` is that command, run as printed, as its own
Bash call, so Claude Code counts the PR, and skipped where none was printed.
The `--verify` line then answers the PR either way:

```sh
.claude/skills/ship-run/scripts/open-pr.sh none --title "chore: set up this repo for Ship" --body-file <body>
<create>
.claude/skills/ship-run/scripts/open-pr.sh none --verify
.claude/skills/ship-run/scripts/update-pr-body.sh <pr> --section "Setup status" --body-file <table>
```

`<body>` and `<table>` are files the run writes first: the body follows the
repo's PR template with the final status table under `## Setup status`, and
`<table>` holds the table alone. `<pr>` is the `number` in `--verify`'s
answer, which is the earlier run's PR when one is open, so the second command
rewrites the table there. With no commits beyond the default branch, there is
nothing to review: switch back and delete the branch.
