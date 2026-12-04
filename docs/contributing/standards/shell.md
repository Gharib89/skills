# Standards: shell scripts

Shell scripts: a mechanic, a host adapter, a template a skill lands, a script
under `scripts/` or `tests/`. The index's portability scope and quoting
exceptions bound these rules.

## The mechanic contract

- **Mechanics print JSON and nothing else on stdout.** Evidence goes to stderr,
  capped at the last 40 lines, with the message of every exit-1 and exit-2
  error. Exit 0 success, 1 the operation failed, 2 tooling. One named
  exception: `request-review` exits 3 when its block's `Quota-check:` declines
  the round (`not reviewed: quota`, nothing posted), an answer and no failure.
  The one call that
  prints something else is `--help`, which every mechanic answers, on stdout,
  with its usage line then its header's `stdout:` block and exit 0 through
  `ship_help`, called before `ship_load_host` so the answer reaches no host.
  What a run makes of all this is
  [skills/ship-run/reference/mechanics.md](../../../skills/ship-run/reference/mechanics.md);
  the `contract` gate enforces it.
- **No host CLI outside a named mechanic.** In this repo's code, `gh` and `az`
  are called only from `skills/ship-run/scripts/host/<host>.sh`; a gating call
  no mechanic performs or prints is a ship defect, not a prose fallback. The PR
  create is the printed one: the adapter builds it and the agent runs it as its
  own Bash call, because Claude Code counts a PR only when the create is the
  Bash command itself (#1239). A run itself may make a direct call no mechanic
  covers through the host's REST form, logged in its Run file's `## Direct
  calls` by `run-file call`, and that is no violation of this rule. One
  documented exception: a CI template under
  `skills/setup-skills/reviewers/`, and this repo's own copy of one under
  `.github/workflows/`, calls `gh` directly. It runs on a runner in a consumer
  repo that has no mechanics checked out, so there is nothing to route through.
  A second: `update-skills`' `heads` reads GitHub's public REST API with `curl`,
  whatever the checkout's host, because the upstreams it reads are GitHub repos
  and an Azure DevOps checkout has no GitHub adapter or credentials to route
  through. A third: `scripts/check-pr-body.sh` reads each `Closes #N` title with
  `gh` as printed evidence, which decides nothing, and it runs in the
  `bump-guard` leg, which loads no adapter. A fourth:
  `.github/workflows/upstream-drift.yml` finds, files and comments on the drift
  issue with `gh`, because `file-issue` takes one label where the drift issue
  carries four, and `comment-issue`'s create-then-verify reads `GET /user`,
  which a workflow token is refused, so it re-reads the comments for its
  mention's table marker before posting; its section rewrite goes through
  `update-issue-body`. A fifth: `setup-project`'s `setup-status` asks
  `gh auth token --hostname github.com` or `az account show` whether the owner
  is signed in, both local reads that reach no host, because it runs before
  Ship and its adapters are installed; the answer decides only its `tools` row.
  A sixth: `scripts/live-run-ship.sh` files, reads and closes issues and PRs,
  deletes branches, and writes its lock refs and their commits, on the fixture
  repo with `gh`, because those writes are a live run's scaffolding around
  Ship, not Ship's own, and the mechanics are what it tests. A seventh:
  `drive-session`'s `frontier` reads a spec parent's
  sub-issues and blocked-by edges with `gh api`, because drive-session composes
  no other skill and may be installed alone, so no adapter is beside it to
  route through; it only reads. An eighth: `retro-run`'s `retro` reads merged
  PRs, their review threads and earlier issues labelled `retro` with `gh api`,
  and creates the `retro` label and one grouped issue with it, for the same
  reason: it composes no other skill, so no adapter is beside it. Each create
  posts once and is never retried; a later run's read of `retro` issues covers
  an issue create whose response was lost.
  A ninth: `super-agent`'s `watch` and `reconcile` read a supervised ticket's
  PR list and issue with `gh api` (`reconcile` also reads the issue of each
  waiting row and of its `--after` blocker, the `blocked_by` list of each
  ship waiting row, the issue of a triage cleanup row for its outcome, and the
  issue of a merged ticket with its parent issue, and the version of
  super-agent's own SKILL.md on its source repo through `contents/`, a read
  `handover` makes too), and its thread with the `t3` CLI,
  for the same reason: it composes no other skill, so no adapter is beside it;
  both only read. Its `claim` posts and deletes its own claim comment with
  `gh api`
  (it never assigns the ticket), and its `intake` reads the ready issues, the
  same way. Its `watch` and `reconcile` also read a remote entry's PR checks
  (`commits/<sha>/check-runs`), `reconcile --fleet` reads a repo's open issues
  and their comments, and `launch record --task` reads the thread with `t3
  thread show`; all only read.
  Its `setup` reads the machine's GitHub accounts with `gh auth
  status` and the linked environments with `t3 environment list`, the same way.
  Its `launch` reads the ticket's labels and title, the repo's default
  branch and, for a ship launch, the repo's installed ship SKILL.md, or with
  `--skill` the named skill's SKILL.md (`contents/`), and for a ship launch the
  ticket's `blocked_by` list, as `reconcile` and `intake` read it too through
  `lib/blockers.sh`, with `gh api`, and its
  `record` reads a thread's worktree with `t3 thread show`, the same way; both
  only read. Its `review-check` reads a PR's changed lines with `gh pr view` and
  the repo's name with `gh repo view`, for the same reason: it composes no
  adapter, and it only reads. Its `second-view` reads the pull requests of a
  document's branch with `gh api` and posts its one comparison comment once,
  never retried, the same way `claim` posts. Its `scorecard review` reads the
  week's merged pull requests, with their reviews and comments, through one `gh
  api graphql` search per repo, the same way; it only reads. Its `checks.sh`
  runs a recurring
  check the owner recorded, which may be a read verb of `gh` on the
  allow-list in `scripts/lib/checks.sh` (`pr`, `issue`, `run` or `release`
  with `view` or `list`, and `pr checks`), for the same reason: it composes
  no adapter, and those `gh` calls only read. It wakes the super agent's own
  thread with `t3 thread send` when a check fires.
  A direct call made in two runs, where this run can see the other, is a
  candidate mechanic, raised as a Ship note.
- **A host create posts once, through create-then-verify.** A 5xx can be the
  response lost on the way back from a POST that landed, so a create is never
  sent through a retrying wrapper: it re-reads before it retries, the way
  `_gh_create_verify` in the GitHub adapter does. The agent's PR create has the
  same shape: `open-pr` re-run after a failed create answers with any PR it
  opened, and `open-pr --verify` reads the PR back. A list endpoint whose whole
  set decides the answer is paged until it ends, because one page truncates the
  list with no error. A path variable (a branch, a ref, a file path) is
  URI-encoded, because a `/` or `#` in it otherwise addresses another resource.
  A read that needs only the newest items, the verify read after a create, sorts
  and bounds its page instead. The `list-paging` gate
  (`scripts/read-lint.sh paging`) fails a `per_page=` read with no `--paginate`
  and no full-page test (`length < 100`) within 8 lines, unless a
  `# paged: <reason>` marker sits on a line of the statement or the comment line
  above it, the reason required.
- **A failed read is never a verdict.** A read that fails (a missing tool, a
  nonzero exit, empty or unparseable output) exits 2 or answers `unavailable`;
  it is never compared, graded or passed on as data. Write the status check
  before the parse: keep the exit status apart from the parsed output rather
  than reading both out of one pipeline, give every `case $?` a failing `*)`
  arm, and use `jq -e` where the value decides the answer. Every instance is a
  silent pass: jq missing makes both sides of a comparison print nothing, and
  `cmp` of two empty outputs exits 0. The `read-verdict` gate
  (`scripts/read-lint.sh verdict`) fails a `gh`, `api`, `t3`, `ffmpeg` or
  `nvidia-smi` capture with no `||` that exits or returns, and no status
  check, after it (not `jq`: a `jq -r` over data the script holds is no
  outside read), and a bare `if jq -e ... <<<"$v"` over a capture never
  checked, unless a `# read-checked: <reason>` marker sits on a line of the
  statement or the comment line above it, the reason required.
- **A mechanic whose bare invocation is a real run declares it.** A mechanic
  whose spec gives its flag a default (a default path) does not require the flag
  to pass the `contract` gate's bare-invocation check: a header line reading
  exactly `# contract: bare-run`, in its first 60 lines, exempts it where the
  gate's list of eight no-positional mechanics does. The gate runs every
  mechanic with an empty home and empty XDG directories, so a default path
  cannot read the machine's own files.
- **A mechanic's header is its contract.** The header comment of a mechanic or
  gate script lists its output keys and exit meanings, and each moves in the
  same hunk as the code that changes it. A header that drifted is what the next
  author reads instead of the code.
- **Moving a default or deleting a guard lists every call path that relied on
  it.** Under the PR body's `## Special things to note`, name each caller that
  reached the old default or guard and what it gets now. A PR promising no
  behaviour change keeps that promise only on the paths someone listed.

## Bash

- **Everything under `skills/` targets Bash 3.2.** A mechanic and its host
  adapter reach a consumer machine as a derived copy and run in whatever shell
  that machine provides, macOS's system Bash included: no `mapfile` or
  `readarray`, no `declare -A`, no `${var,,}` or `${var^^}`. The failure mode is
  why it is a rule rather than a preference: the mechanics run
  `set -uo pipefail` with no `set -e`, so on Bash 3.2 `mapfile` prints
  `command not found`, execution continues, and the mechanic answers on whatever
  the failed call left behind, which is nothing. A silent pass, where a
  portability nit would be a loud one. The other constructs fail differently
  (`declare -A` reports an invalid option, `${var,,}` is a bad substitution that
  aborts the script), and none of them is caught by reading the diff on a
  machine running Bash 5. **Precedent for a mechanic comes from `skills/`
  alone**, whatever idiom a repo-local script uses. The `contract` gate fails on
  the four constructs named here; the rule is wider than the grep, so a Bash 4
  feature it does not name is still a violation. A skill that needs Linux-only
  tools states its operating system in its `SKILL.md`, and the Bash syntax rule
  still applies to it.
- **Every executed script sets `-u` and `-o pipefail`.** A mechanic sets `set
  -uo pipefail` and no `-e`, so a failed step reaches the code that turns it
  into a JSON answer; a script with no such answer to give, such as the Cloud
  bootstrap script setup-skills lands, may add `-e`. A file only ever sourced
  (`_lib.sh`, a host adapter, `tests/lib.sh`, a fake) inherits its caller's
  options and sets none, so it does not change them under the caller.
- **Capture a writer's output before `grep -q` reads it.** `grep -q` exits at
  its first match, so a writer still writing dies of SIGPIPE (141) and, under
  pipefail, the pipeline reads as no match. On #758 the `version-lines` gate
  used `writer | grep -q pat` to decide "this file removed a version line" and
  could wave a real bump through: it failed in 7 of 3,840 runs at 48 in
  parallel. Read the captured value with a here-string: `grep -q pat <<<"$out"`.
  The `contract` gate refuses a quiet grep after a pipe in any pipefail shell
  file under `skills/`, `scripts/`, `tests/` or `.claude/hooks/`, naming the
  line.
- **Quote every expansion Bash would split or glob.** An unquoted `$var` in a
  command's arguments splits on whitespace and expands `*`, so a path with a
  space becomes two arguments. The places Bash never splits are the index's
  quoting exceptions.
- **A value written into a command string that runs later is shell-escaped.** A
  hook command in generated settings, an `eval`, a line written to a script: the
  string is parsed again when it runs, so a single quote, `$`, backtick or
  backslash in the value breaks or rewrites the command, and quoting the
  variable at the write site does not prevent it. Use the skill's own
  single-quote escaper where it has one (`sa_shq` in
  `skills/super-agent/scripts/lib/home.sh`), else `printf '%q'` where Bash
  parses the string, never bare double or single quotes around the value.
  `sa_shq`'s form suits any POSIX shell, `printf '%q'` only Bash; a string a
  non-shell parser reads (a systemd unit line, JSON) is escaped for that parser,
  and its test parses it back with that parser. The generator's test feeds a
  value holding a single quote (and, where the value is free text, `$` and a
  backtick), runs the generated command or parses it back, and asserts the value
  arrives unchanged: a syntax-only check such as `bash -n` passes a command that
  injects. On #1413 the super agent's settings wrote `bash '<path>/guard.sh'`
  with the path in plain single quotes, so a skill path holding `'` produced
  invalid shell and the guard never ran. A command a doc hands to a reader falls
  under the prose standard's "A command or YAML block a skill hands a consumer
  runs as written", not this rule.
- **Every `mktemp` is paired with a trap.** `trap 'rm -f "$f"' EXIT` at script
  top level, `trap 'rm -f "$f"; trap - RETURN' RETURN` for a file created inside
  a function. An interrupted run between the `mktemp` and the `rm -f` otherwise
  leaves the file in the system temp directory. The RETURN trap clears itself
  because bash leaves it armed after the function returns, so it would fire
  again in the caller, where the callee's `local` is out of scope and `set -u`
  aborts the mechanic. The one exception is a function called from another
  function that already holds a RETURN trap: a RETURN trap set in the callee
  REPLACES the caller's rather than nesting under it, so arming one disarms the
  caller's cleanup. The callee then takes an explicit `rm -f` instead, and only
  where it has a single exit path for that `rm` to sit on; the comment says
  which caller's trap it is protecting.

## State and environment

- **A state write made in more than one step commits its mark last.** A ledger,
  cache or log written in steps persists the mark that says a step is done only
  after every step that can fail, rewrites a whole file through a temp file
  created beside the target (`mktemp "$target.XXXXXX"`, since a rename across
  filesystems is a copy) and a rename (an append to a log is the exception,
  since it never truncates), and is idempotent when repeated or retried after an
  interrupt. Otherwise a failure in the middle leaves a mark standing for work
  that never happened, or a retry that skips it. On #1417 a state file
  overwritten in place left a truncated file that loaded as `{}` and sent a
  second wake; on #1421 `sa_update` persisted a need's `alerted` mark before the
  alert append, so a failed append lost the alert for good; on #1438 `quota.sh`
  saved the new wake before the history append, so a retry took the saved-wake
  fast path and never appended; on #1443 `take B3` appended a `taken` event on
  every repeat, so one point counted twice. The rule's test fails the middle
  step, or interrupts it, and re-runs. A host write follows "A host create posts
  once" above.
- **A root the caller can set reaches every call and every generated unit that
  reads under it.** A `--fleet`-style flag, an `XDG_*` variable or
  `CLAUDE_CONFIG_DIR` is passed to each call and written into each unit (a
  systemd timer, a hook command) that reads under it, and an unset or empty root
  falls back to its default, never to an empty prefix. The bare invocation check
  in "A mechanic whose bare invocation is a real run declares it" proves only
  that a default path reads no machine file, not that a custom root arrives
  everywhere. On #1412 an unset `CLAUDE_CONFIG_DIR` expanded to `/projects`; on
  #1417 a custom `XDG_STATE_HOME` and `XDG_CONFIG_HOME` were not carried into
  the timer unit; on #1432 the rule exclusion was fixed to `$HOME/.claude/rules`
  though `sa_transcript_roots` accepts other roots; on #1436 a non-default
  `--fleet <file>` was dropped on the `record` and `reconcile` paths.
- **A tool outside POSIX and the repo's declared dependencies is probed before
  use, with a stated fallback.** A missing tool never reads as a pass: an exit
  127 fails closed. On #1441 GNU `timeout` is absent on default macOS, so every
  quota check exited 127 and failed open.

## Matching and comparing

- **New pattern-matching code is tested against adversarial inputs.** Delimiters
  inside the field, option groups, field-versus-line anchoring, and the path
  where the tooling itself fails; and the inputs reviewers keep finding: an
  empty value, a sentinel equal to another sentinel, an argument with spaces,
  `..` or an absolute path, a prerelease version, a GFM table's alignment row, a
  title prefix a human can type, and decoy text outside the block being
  validated. Ten lines of regex read as correct and answer wrong on the input
  nobody wrote a case for.
- **Both sides of a comparison pass through one normalising step.** An identity
  (a login's case, a `[bot]` suffix) or a timestamp (`Z` against `+00:00`,
  fractional seconds) read from two sources goes through the same function on
  each side before it is compared, rather than one side being reshaped to match
  the other's format. Otherwise the comparison fails on format while the values
  agree, or passes on a format both sides lost.
- **A repo, key or path in `skills/super-agent/scripts` goes through
  `_lib.sh`.** Compare `norm_repo` and `norm_path` (jq, from `$sa_jq_norm`) or
  `sa_key` on both sides, never a hand-rolled `ascii_downcase`, `tr A-Z a-z` or
  `[ "$repo" = "$other" ]`; `tests/super-agent-normalise.test.sh` greps for
  those (bar a quota bucket id, a branch slug and a reviewer login, which name
  no repo). Each
  repo comparer has a mixed-case case under `tests/`, mostly in that file, and
  `place`, `fleet` and `brief` in their own `super-agent-*.test.sh` files; the
  area path has a trailing-slash case too. A machine name is the exception: a
  fleet key is looked up exactly (`.machines[$m]`), so it stays exact.

## Splitting a file that outgrew the size limit

The limit is in `scripts/token-limit-check.sh`. Where the pieces go depends on
who shares them:

- A library several scripts source goes in a `lib/` folder beside them
  (`skills/ship-run/scripts/lib/`), sourced by one entry point (`_lib.sh`). It
  never goes in as `*.sh` siblings in `scripts/`: `contract-check.sh` and
  `mechanic-help` treat every top-level script there as a mechanic.
- Pieces private to one script go in `<script>.d/` beside it
  (`scripts/contract-check.d/`, `skills/ship-run/scripts/poll-pr.d/`).
- A split test file's shared fixtures go in `tests/<name>-lib.sh`
  (`tests/run-file-lib.sh`), sourced after `tests/lib.sh`.
- A sourced file carries `# shellcheck disable=SC2034,SC2154` with a reason only
  where ShellCheck cannot see the sourcing script's variables.
- A JavaScript module follows the same split: a folder named for the concern
  beside the entry module (`skills/explainer-video/scripts/gates/`, `render/`,
  `lib/backend/`), re-exported or imported by the entry so importers keep
  working.
