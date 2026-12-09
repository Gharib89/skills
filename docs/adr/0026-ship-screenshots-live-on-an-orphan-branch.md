# Ship's screenshots live on an orphan branch, never on the PR branch

Ship pushes the screenshots of a UI change to an orphan branch, `ship-screenshots`, under `<pr>/<head-sha>/`, and the PR body links to them there. Committing them to the PR branch would carry the PNGs into the default branch with every squash merge, and a CI artifact neither renders inline nor outlives its retention. At the merge gate, in either lane, Ship prunes the sets of superseded heads and keeps the newest head's set, the one the merged PR body shows; each link is pinned to a commit, so an older set's link still resolves after the prune.

## Considered Options

- Commit the PNGs to the PR branch: simplest link, but binaries accumulate in the default branch.
- Link a CI artifact: not inline, expires, and needs a CI leg that runs the browser.
