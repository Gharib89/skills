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
