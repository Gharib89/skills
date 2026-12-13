# Fetching CI-rendered screenshot baselines

Ship has no step that downloads a CI run's test artifact and writes the
rendered images over a repo's committed screenshot baselines. A repo whose
baselines render on one platform (Playwright's `-chromium-linux.png`, made in a
Linux CI job) and whose runs happen on another (a macOS host) produces those
baselines with a script of its own, named in its ship profile.

## Why this is out of scope

The step is specific to one test runner and one CI layout. It has to know the
artifact's name (`playwright-report`), the runner's naming of a failed image
(`*-actual.png`), how that name maps back to a baseline path, and the CI host's
download command (`gh run download`). Ship reads none of those today: its
`Baselines:` profile line only says which committed files are baselines, so a
generic script would need a new profile line per fact and would still fit only
Playwright on GitHub Actions.

The repo already owns everything the step needs, and has a better option than a
CI round trip: render the baselines locally in the runner's Linux image, for
example

```sh
docker run --rm -v "$PWD":/work -w /work/e2e mcr.microsoft.com/playwright:<version>-jammy \
  npx playwright test --update-snapshots
```

which gives the same `-linux` names without a push, a red CI and a download. A
repo script for either route goes in the profile's Verification (its `Run:` or
a note beside `Baselines:`), so every run takes the same step, and the
committed baselines still lead the PR body's `## Screenshots` section through
`Baselines:` for review.

## Prior requests

- #1639: "ship: no step fetches the Linux screenshot baselines CI produces"
