# Standards: tests

Tests: anything under `tests/`. The kinds of test this repo runs, and how each
is driven, are listed once, in the ship profile's `## Local gate` section in
[docs/agents/ship.md](../../agents/ship.md); a new kind adds its line there. The
index's clock exception bounds the clock rule below.

## Proving a test

- **A behavioural claim about a mechanic or gate script earns a case in the
  suite.** A PR that adds or changes what a script does adds the case that
  shows it, under `tests/`, where it survives the run that made it; a
  scratchpad probe does not.
- **A new test is run once with the fix reverted, and confirmed red.** A test
  written to prove a fix proves nothing until it has failed for the reason it
  exists: revert the hunk, watch the case fail, restore it, watch it pass. A
  case can stay green with its fix reverted because an earlier step it drives
  fails first, and it survives until someone happens to mutate it. Neither
  reviewer can see this from a diff: a vacuous assertion reads exactly like a
  sound one, so the proof is the author's and belongs before the push.
  `skills/ship-run/scripts/revert-red.sh <test> <path>...`, Ship's mechanic,
  runs that revert and exits 0 only when the test goes red; commit the test and
  the fix first, since it reads committed state.
  `run-file prove <test> <path>... --issue <issue>` runs it and, on that red,
  writes the `Reverted-fix:` line naming the head it ran on; `run-file close 4`
  refuses without one per test file the diff adds or changes, and refuses a
  hand-written red line or one whose test or reverted path changed since that
  head.
- **A test of a window, a duration or an accepted number covers its
  boundaries.** The input shorter than the window, and the one ending exactly
  on the last frame or tick, each get a case: the middle of the range passes
  while an off-by-one hides at the edge. #763's strip ran past a short scene,
  and #764's settle test ended on the scene's last frame. A number a validator
  accepts gets its largest and smallest accepted values, and zero where
  admitted, carried through the arithmetic that uses them, whose output must
  stay finite and exact: #906's 309-digit chart value drew `Infinity` and
  `NaN`, and #918's `fieldBlur: 1e-162` underflowed to `NaN%`.
- **A negated fixture accompanies a test that asserts on prose.** Assert on a
  word the change introduced, and run the assertion once against the sentence
  with its meaning negated: it must fail. An assertion on a word the old text
  already held stays green whatever the change did.
- **A test asserts exactly what its name claims.** A case named for a refusal
  asserts the refusal's exit code and reason, not only that something failed;
  a name that claims more than the assertion checks reads as coverage that is
  not there.
- **A validator gets a negative control.** Beside the inputs it must accept, a
  validator's test carries one it must refuse, because a validator that accepts
  everything passes every positive case.
- **Folding or deleting a test names what each removed case uniquely covered.**
  Under the PR body's `## Special things to note`, list each case removed and
  the case that now covers what it alone covered, or say the coverage is
  dropped and why. A refactor of the suite otherwise drops coverage with every
  test still green.

## Fixtures, fakes and stubs

- **A fixture holds exactly one violation.** A failing fixture carrying two lets
  the case pass while only one of the checks it is named for works; a passing
  fixture beside it holds none.
- **A Host fake default is an answer some real adapter returns.** A default
  shape no host sends proves the mechanic against nothing, and the mechanic then
  meets the real shape for the first time in a consumer's run.
- **A stub that is asserted on records to a file on disk.** Any `$( )`, pipe or
  `&` on the path between the code under test and the stub runs the stub in a
  subshell, where `LAST_PATH=$1` dies with it and the assertion reads empty
  whatever the function did: a test that fails on correct code, the expensive
  direction. `pathlog=$(mktemp)`, paired with its trap, then
  `api() { printf '%s\n' "$1" > "$pathlog"; ...; }` and assert on
  `$(cat "$pathlog")`. Check how the code calls the stub before writing the
  recorder.
- **A test that asserts on a time reads the clock only through a stub it
  controls.** A fixture whose result depends on the time of day is a defect
  rather than a flake, so put a `date` stub on PATH and assert against the time
  that stub returns. A fixture that hardcodes a late hour, or computes now plus
  two minutes, goes red when the run crosses midnight. The `clock` gate
  (`scripts/clock-lint.sh`, a row of `full` and a hook on an edited test file)
  fails a `date` call that reads the current time: one with no `-d`, or a `-d`
  relative to now (`2 hours ago`). A conversion of a fixed time (`date -d
  @<epoch>`) is no read, and neither is a file that defines a `date` stub. An
  elapsed-time bound the clock exception allows carries the marker
  `# clock-exception: <reason>` on its line, the reason required; a site that
  cannot be fixed without changing a script under `skills/` carries it with that
  reason.
- **A test that makes a file unreadable or unwritable skips under root.**
  `chmod 000` and `chmod -R a-w` do not stop root from reading or writing, and
  a Cloud sandbox runs as root, so guard any permission case (and any `id -u`
  assertion) on `[ "$(id -u)" -ne 0 ]` and report it skipped there rather than
  letting it fail for the wrong reason (#1438, #1443).
- **A test run under a bare fixture PATH links every tool it calls.** A tool the
  fixture does not link is absent, or resolves to something else, and an
  assertion then passes vacuously: on #1438 a test called `find` and `id` under
  the bare PATH, which it did not link.

## Replay cases

- **A super-agent incident earns a replay case before its fix.** A replay case
  is `tests/super-agent-replay-<incident>.test.sh`, `<incident>` a short slug
  of what went wrong. Its header names the dated incident (the day, the ledger
  entry or issue, and what the super agent did), so the case reads as the
  record of why it exists.
- **Its fixture is hand-built.** It drives the scripts through
  `tests/super-agent-fake.sh` with a ledger, logs and transcript lines written
  in the test to reproduce the incident's shape; no real ledger, transcript or
  thread content is copied in, since those name private repos and people.
- **It is proven red on the incident's version first.** Run it against the
  scripts as they were at the incident's version and watch it fail for the
  incident's reason, then against the fix and watch it pass; the revert-red
  proof above is the same step for the fix's own hunk.
