# The audit run

`/ship-run --audit <pr>` takes a **contributor PR**, one someone else opened,
by hand or through a Ship run on another machine, to the merge gate and, on the
owner's "merge", through it. It is attended only, takes no issue number, and
holds no claim: the contributor's run holds the issue. Its issue argument to
every mechanic that takes one is `none`, and its Run file is keyed by the slug
`audit-pr-<pr>`, `<where>` being `--issue audit-pr-<pr>`. Given an issue number,
free text or `--unattended` too, call `preflight <issue|none> --audit <pr>
[--unattended]` as given: it refuses with an `audit refused: <why>` error, the
stop, before `prepare`.

The ten phases run as SKILL.md has them; this file lists only what changes, and
a replacement step satisfies any `Done when:` naming the step it replaces.

## Before phase 0

`run-file init audit-pr-<pr> --from-profile`. A fresh Run file holds no
`Round:` line, so each reviewer's `Cap:` starts unspent: the contributor's
rounds read a head this audit changes. Where the PR closes an issue, its
`read-issue` (a read that claims nothing) supplies the criteria, each added with
`run-file note Criteria <text>`.

## Phase 0: admission and the worktree

`preflight --audit <pr>` in place of `preflight <issue>`. On `ok`, its `audit`
names `{pr, slug, branch, head_sha, base_ref}`; a `not auditable: <detail>`
reason stops the run before any change. Then `isolate --audit <pr>
<audit.branch>` with the profile's `Carry:` files: it checks the PR's branch out
into the worktree `audit-pr-<pr>`, reusing one that is clean at the PR's head.
A head on a fork is not on origin and stops `no PR branch on origin`, since this
audit pushes its fixes to the PR's branch.

## Phase 1: the gate read

No claim. Read the PR's gate, recording each item with `run-file note "Audit
gate" "<item>: <value>"`:

- **State**: `read-pr <pr>`'s `state`, `mergeable` and `head_sha`.
- **Behind the base**: `base-fresh` in the worktree, its `behind`.
- **CI legs**: `poll-pr <pr> --brief`'s checks, each a leg the profile's `## CI`
  `Legs:` names, a skip its `No-checks legal:` admits (an expected skip), or
  neither.
- **Threads**: the same poll's unresolved threads.
- **Rounds used and missing reviewers**: its reviews per `## Reviewers` login,
  and each reviewer with no round on the PR.
- **Commits after the last review**: `git log <reviewed sha>..<head>` from the
  commit the latest review read. Read each such commit's diff before any proof
  runs, and record what it changes.

Behind its base, merge the base in (`git merge origin/<base_ref>`, never a
rebase), repair conflicts and what the merge breaks, and commit.

## Phases 2 to 5: the PR's whole diff

The PR's change is the audit's subject, so every phase reads the three-dot diff
`origin/<base_ref>...HEAD`, not the audit's own commits alone. Phase 2 fixes
each finding test-first on the PR's branch. Phase 3 runs every Verification
whose `Applies when:` or `Paths:` matches that diff, the suites CI skips on a
PR among them. Phase 5 runs the full local gate on the head: where the gate
reports a check `deferred-to-ci`, run the profile's full rung locally too. Run
each CI leg the gate read found skipped under `No-checks legal:` (an e2e suite
CI runs only off a PR) locally on the head as well, whatever the diff touches.
Record each of these results with `run-file note Verification`.

## Phase 6: the same PR

`open-pr none --rework` pushes the audit's commits to the PR's branch and
answers with the PR, creating none. Leave the contributor's title and body, and
skip `reflect`.

## Phase 7: reviewers

Rounds run as a rework's do, `created_at` null: an `on-request` reviewer's round
1 skips the poll for a round the host opened unbidden, and an `auto-once`
reviewer exits `not reviewed: auto-once round spent by the contributor's run`.

## Phases 8 and 9: the gate and the merge

`ci-wait <pr> --save audit-pr-<pr>`. Post the summary with `comment-pr <pr>
--body-file`, naming the gate read and each commit the audit pushed, and stop
at the gate. On the owner's "merge":

1. `run-file gate admit human --head <head> --issue audit-pr-<pr>` at the
   reviewed head.
2. `merge <pr> none <head> --run audit-pr-<pr> --worktree <worktree>`.
3. `read-pr <pr>` answers `state: merged`, the REST read that the merge landed.
4. `cleanup none <audit.branch>`, which removes the audit's worktree and its
   local branch.
