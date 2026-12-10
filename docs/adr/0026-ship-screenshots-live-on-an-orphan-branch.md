# Ship's screenshots live on an orphan branch, never on the PR branch

Ship pushes the screenshots of a UI change to an orphan branch, `ship-screenshots`, under `<pr>/<head-sha>/`, and the PR body links to them there. Committing them to the PR branch would carry the PNGs into the default branch with every squash merge, and a CI artifact neither renders inline nor outlives its retention. At the merge gate Ship prunes the sets of superseded heads and keeps the newest head's set for good, since the merged PR body links to it.

## Considered Options

- Commit the PNGs to the PR branch: simplest link, but binaries accumulate in the default branch.
- Link a CI artifact: not inline, expires, and needs a CI leg that runs the browser.

## Amended by #1630

Screenshot baselines the repo commits itself (a profile's `Baselines:` globs) are the exception: they already sit on the PR branch and its base, so the body links each one in place, pinned to the merge base for a before and the head for an after, and nothing is copied to `ship-screenshots` or pruned.
