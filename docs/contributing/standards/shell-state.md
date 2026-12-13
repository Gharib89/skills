# Standards: shell state and environment

Split from [shell.md](shell.md) for its size limit, and bound by the same
scope: state writes, state locks, caller-set roots, tool probes and the Git
floor.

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
  once" in [shell.md](shell.md).
- **A state lock is held only around reading and writing local state.** A call,
  or a run of calls, that leaves the machine or waits on another process (a
  network call, SSH, a call to another agent or tool such as T3 or `gh`) runs
  after the lock is released when it has no bound, or when its total time under
  the lock can exceed the lock's wait timeout. Three calls of 30 seconds each
  qualify, though none outlasts a 30-second wait alone. The order is release,
  make the call, take the lock again to record the result, and re-read the
  state under it before writing, since another writer may have changed it
  meanwhile. A local command such as `jq` or `mv` stays under the lock. Where
  two processes could start the same external action, claim it under the lock
  first, with a marker a second starter respects, so only the claimant makes
  the call, and write the result only while the claim is still its own. A call
  made under the lock makes every other writer wait on it, and each gives up if
  it outlasts the wait. On #1597 a need-thread start ran
  its T3 calls under the ledger lock, longer than the 30 seconds other writers
  wait; the fix claims the need under the lock, starts the thread unlocked, and
  writes the result under the lock again while the claim is still its own. On
  #1599 the SSH loop over remote machines ran under the posture file's lock
  with no time limit; the fix runs the loop after unlocking, bounds each call
  with `sa_bounded`, and takes the lock again to record the machines that
  answered. The rule's test makes the external call slower than the lock's wait
  and shows a second writer still gets the lock.
- **A root the caller can set reaches every call and every generated unit that
  reads under it.** A `--fleet`-style flag, an `XDG_*` variable or
  `CLAUDE_CONFIG_DIR` is passed to each call and written into each unit (a
  systemd timer, a hook command) that reads under it, and an unset or empty root
  falls back to its default, never to an empty prefix. The bare invocation check
  in [shell.md](shell.md)'s "A mechanic whose bare invocation is a real run
  declares it" proves only that a default path reads no machine file, not that
  a custom root arrives everywhere. On #1412 an unset `CLAUDE_CONFIG_DIR`
  expanded to `/projects`; on #1417 a custom `XDG_STATE_HOME` and
  `XDG_CONFIG_HOME` were not carried into the timer unit; on #1432 the rule
  exclusion was fixed to `$HOME/.claude/rules` though `sa_transcript_roots`
  accepts other roots; on #1436 a non-default `--fleet <file>` was dropped on
  the `record` and `reconcile` paths.
- **A tool outside POSIX and the repo's declared dependencies is probed before
  use, with a stated fallback.** A missing tool never reads as a pass: an exit
  127 fails closed. On #1441 GNU `timeout` is absent on default macOS, so every
  quota check exited 127 and failed open.
- **Everything under `skills/` may assume Git 2.38, and probes a Git feature
  above it with a stated fallback.** 2.38 is the floor the code already relies
  on with no fallback: ship-run's clean-gate walk (`covers` in
  `run-file-phase-gates.sh`) runs `git merge-tree --write-tree` and fails closed
  without it, and the `tooling` check refuses such a Git in a cloud or
  unattended run. A newer feature runs only after a probe shows it works, and
  the code says what it does otherwise; a feature at or under the floor needs
  no probe. On #1501 `git worktree list -z` (Git 2.36) went in unprobed while
  no floor was written down to judge it against.
