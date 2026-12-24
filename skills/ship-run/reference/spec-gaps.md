# Phases 1 and 2: when the issue and the tree disagree, or outgrow one PR

## Contents

- [An anchor that changes a criterion](#an-anchor-that-changes-a-criterion)
- [A criterion no mechanic can perform](#a-criterion-no-mechanic-can-perform)
- [Needs-split](#needs-split)
- [A split run](#a-split-run)

Read this file only on its branch: an anchor the tree contradicts that changes
a criterion, a criterion asking for a host action no mechanic performs, a
change you judge too big for one PR, or [a split run](#a-split-run), which
phases 6 and 9 also send you to. The common path is
[implement.md](implement.md).

## An anchor that changes a criterion

1. Rewrite the issue section the anchor sits in to match the tree with
   `update-issue-body <issue> --section <name> --body-file <path>`, the
   original section kept below the rewrite in a column-0 `<details>` block. The
   mechanic carries that `<details>` record through every later write to the
   section, so a later file holds the new content alone. An anchor in
   the preamble, which the mechanic leaves alone, is restated in the section
   whose criteria build on it.
2. Build against the rewritten criteria, and log the substitution in the
   deviations log.

A contradiction that leaves the issue nothing to build is the `mis-specified`
stop instead.

## A criterion no mechanic can perform

A criterion that asks for a host action no mechanic performs (a repo setting, a
branch protection, an installed app) is one the run cannot meet, and the run
never shrinks the issue's scope on its own authority: the criterion stays
verbatim in the issue body.

- **Unattended**: deliver the rest, log the gap in the deviations log, and list
  the criterion on the merge summary's `Unmet criteria` item with the action a
  human must take ([unmet criteria](merge-gate-branches.md#unmet-criteria)).
- **Attended**: ask the human which way before building; an answer that the
  issue is wrong is the `mis-specified` stop, and one to build the rest makes
  it an unmet criterion as above.

## Needs-split

Whether the change outgrows one PR, or needs a redesign the issue did not
scope, is judgment, and it often shows before the diff size does. Tells worth
weighing, as examples rather than thresholds:

- **The same workaround recurring**: another copy of one shim, guard or special
  case, which the design the issue assumed should have made unnecessary.
- **Escape-hatch types**: an `any`, a cast, an untyped map or a stringly-typed
  field added only so the change fits the code around it.
- **A wide blast radius**: one signature, file format or vocabulary value whose
  change must reach many call sites in lockstep (ten or so is a fair mark).

The split proposal is a set of tickets, each landing green on its own. Where
the change reshapes something callers reach, those tickets follow expand,
migrate, contract: **expand** adds the new shape beside the old one with no
caller switched; **migrate** moves the callers over in batches sized by the
blast radius, one ticket per batch; **contract** removes the old shape once
nothing reaches it. Give each ticket its title, its criteria and the ticket it
is blocked by.

Attended, a human who answers the proposal with "ship the first part in this
run" starts [a split run](#a-split-run).

## A split run

Attended, the human may answer `needs-split` with "ship the first part in this
run". The run goes on as a **split run**: its PR closes that one **sub-issue**,
and the run's own issue, the **parent**, stays open for the other parts. It
needs the sub-issue's number: where the part is not filed yet, ask the human to
file it and give you the number.

Before going on:

1. Record it, since nothing else in the Run file names the sub-issue: `run-file
   note 'Design and plan' 'Split run: the PR closes #<sub-issue>; parent
   #<parent> stays open' --issue <parent>`.
2. Claim the sub-issue, `manage-issue <sub-issue> take --fresh`, so no other run
   selects it. `merge` frees both claims; a hand-back of the parent also owes
   `manage-issue <sub-issue> release`.
3. Add each criterion the sub-issue has and the parent lacks, with `run-file
   note Criteria <text> --issue <parent>`.

The worktree, the branch with its `-<parent>` suffix and the Run file keep the
parent's number, and every call takes the parent, bar the steps above and these:

| Call | How a split run makes it |
|---|---|
| `open-pr`, to create | `open-pr <parent> --title ... --body-file ... --closes <sub-issue>` |
| `open-pr --verify` | `open-pr <parent> --verify --closes <sub-issue>` |
| `reflect` | twice: `reflect <sub-issue> <url>` and `reflect <parent> <url>` |
| `merge` | `merge <pr> <parent> <head> --closes <sub-issue>` |

The body carries `Closes #<sub-issue>` and `Part of #<parent>`. In the body, the
PR title and every commit message, name the parent only as `Part of #<parent>`
or a bare `#<parent>`: GitHub closes it on any closing keyword before its
number, prose such as "would have closed #<parent>" included. `open-pr` and
`merge` refuse a body or a title that closes it, the repo named as the `origin`
remote names it. Yours to check: a renamed repo's other name, and the commit
messages, where, as in a title, backticks do not shield the keyword.

A parent closed that way shows after the merge as `parent_open: false`. `merge`
does not reopen it: report it, ask the human to reopen it, then run the same
`merge` again, which answers `true`.

A parent criterion this PR does not ship is `not met`, its reason naming the
part that will ship it, and holds the clean gate for a
[waiver](merge-gate-branches.md#unmet-criteria). The merge summary says that
"merge" closes #<sub-issue> and leaves #<parent> open.

A session that lost the run comes back with `/ship-run <parent> --resume`. Its
`resume.pr` is null even with the PR open, because no PR closes the parent:
`open-pr <parent> --verify --closes <sub-issue>` names it. `--rework` finds its
PR the same way, so on the parent it stops `not reworkable`.
