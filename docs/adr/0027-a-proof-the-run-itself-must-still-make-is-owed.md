# A proof the run itself must still make is `owed`

Some Verification proofs need a subject the run creates after phase 3: the `github-mechanics` read-back of the footer and preamble needs the run's own PR after its phase-7 `update-pr-body` write. Phase 3 cannot close on that proof, and no result word describes it, so a run either passes early, writes `n/a`, or has `close 3` refused. Decided while triaging #1650, and not yet implemented: a Verification proves on a scratch fixture PR wherever that proves the same behaviour, and only where the run's own PR is essential does phase 3 record a new result word, `owed`, a proof still due that the late `close 3 --result` replaces with the real word. An `owed` result holds the clean gate, and so does a real result recorded at a head that no longer covers the PR head, as #1650's criterion that missing or stale proof holds the gate requires.

## Considered Options

- **`unexercised` (rejected):** it means a subject another actor creates never appeared. Ship creates its own PR, so the word would hide a proof the run can and must make.
- **A fixture PR for every case (rejected as the only route):** it covers the body write itself, but whether this run's footer and closing reference survive its own rewrite is a fact only that PR holds.
- **A new word only (rejected as the only route):** it would leave proofs a fixture can make at phase 3 waiting until the end of the run.
- **`pending`, `awaiting-pr` or `late` as the name (rejected):** `pending` already means no result recorded yet in the Run file, `awaiting-pr` names the wrong wait (the body write, not the PR), and `late` says nothing about holding the gate.

## Consequences

None until the #1650 slice that adds `owed` lands; that slice adds an `## Amended by #<n>` section recording what it changed.
