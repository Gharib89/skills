# The owner's audit of a contributor PR is a ship-run mode, not a skill of its own

A repo owner whose contributors open PRs, by hand or through `/ship-run` on their own machines, had no skill for the step before merge: auditing and testing someone else's PR. In personal-life-hub the owner audited PRs #108 and #109 by hand on 2026-12-07, and each agent rebuilt the procedure and diverged on how to merge and what to clean up (#1598).

The audit is an **audit run**, a mode of ship-run invoked on a PR number (`/ship-run --audit <pr>`), the way `--rework` is a mode that adopts an existing PR with a Run file of its own. It reuses ship's profile reader, Run file and scripts in place: the gate read, the base-freshness check, the review round, `run-file gate admit human` and `merge.sh <pr> none <head> --run <slug>`, and cleanup. What is new is the audit's own steps: repairing what a base merge breaks beyond textual conflicts, local proof of the suites CI skips, live checks chosen by the profile's Verification entries, and the audit ledger its cleanup reads.

## Considered Options

- **A separate `/audit-pr` skill (rejected):** five of its eight steps map onto ship-run scripts, so it would either call into ship-run's folder across skills or copy the scripts, a second copy this repo treats as a finding.
- **Extending `--rework` to a PR it did not open (rejected):** a rework run is keyed on an issue whose claim is the caller's own, and keeps that claim; a contributor PR's claim belongs to the contributor's run.
- **A ship-run mode keyed on the PR (chosen).**

## Consequences

- The owner's merge is a `human` admission in the audit run's own Run file, merged through the existing `merge.sh` route; no second admission path is added to `merge.sh`, and a REST merge that bypasses it is not a designed path.
- The audit fixes its findings test-first and pushes them to the PR's branch, since its base merge already writes there.
- Every audit keeps an audit ledger, and runs on its own database and ports where the profile gives a recipe for that.
- Live checks are chosen by the profile's `## Verification` entries, with long device recipes in a repo doc an entry links to.
- An audit run is attended only, like a rework run: its merge needs the owner's word, and its live checks may need a key or a device only the owner has.
- Where the audit cannot push to the PR's branch (a fork with maintainer edits off), it falls back to reporting its findings as review threads and stops at the gate.
- Each audit run starts a fresh review cap per reviewer, since the contributor's rounds reviewed a head the audit has changed.
- Without an isolation recipe, an audit takes a machine lock on each shared resource it uses (a local database stack, an emulator), so two audits wait on each other instead of clashing.
- The audit adds no checks of its own for semantic merge breaks such as clashing migration versions: local proof after the base merge catches what tests cover, and the rest belongs in each repo's own CI.

## Amended by #1604

The report-only fallback covers every head on a fork, maintainer edits on or off: ship pushes only to origin's branches, and pushing to a fork's branch would be a push route of its own. Preflight's audit answer carries `push`, true only for a head on origin, and `push_detail` naming the fork and its maintainer-edits setting. `merge` reads the fork off the PR, deletes no branch on origin, and keeps the merged head for cleanup under the audit's local branch. A report-only audit checks the head out from `refs/pull/<pr>/head` onto a local branch with no upstream, posts each finding with `post-thread`, and its merge-gate summary carries the audit section (blockers, things to weigh, what stays on the machine). Azure DevOps serves no `refs/pull/<pr>/head`, so a fork PR there stops at the checkout.

## Amended by #1603

The isolation recipe is the profile's optional `Audit isolation: <executable>` line under `## Worktree`, beside `Carry:` and `Bootstrap:`, since it is a per-repo setup step and not a property of one Verification: `audit-ledger recipe` runs it once after the ledger's baseline, and what it prints, in the `Teardown:` item grammar, becomes ledger entries that cleanup undoes. The lock is an `audit-ledger lock` on a resource named by a plain word, a directory under ship's machine-wide state taken by `mkdir`, so audits in different repos that share an emulator serialize too. It is a ledger entry, so cleanup releases it. Its holder is the session process above the call, with its start time, so a lock whose session died is found stale and broken without the owner.

## Amended by #1687

An audit accepts a green CI leg on the same head as proof of every check the local gate defers to it, before and after a base move, and no longer runs the profile's full rung locally. Flaky detection (the one warm-up re-run that tells `flaky` from `break`) is dropped for the suites CI covers: it needs a local run of the whole suite, which repeats what the leg already proves on that head and costs the owner's machine minutes to an hour. The price is that a CI-covered suite failing only now and then shows as a red leg to re-run rather than as a named `flaky` line. Suites CI skips on a PR still run locally through `run-file suite`, flaky detection included. A report-only audit's local base merge has no CI run, so its deferred checks wait for the head the contributor pushes with the base merged in.
