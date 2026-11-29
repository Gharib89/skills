# Second views

## Contents

- [What it is](#what-it-is)
- [On the owner's phrase](#on-the-owners-phrase)
- [The automatic view](#the-automatic-view)
- [Running it](#running-it)
- [Take B3](#take-b3)
- [The trial](#the-trial)

`scripts/` is under this skill's base directory.

## What it is

A **second view** sends one fixed brief to two vendors: a fresh-context Claude
run (A) and Codex (B), with Grok standing in for Codex once when Codex cannot
run or fails. Each writes a **blind read** of at most 7 numbered points without
seeing the other's, and one headless merge sorts the point ids into the
**comparison**: both raised, only A, only B, they disagree. `second-view.sh`
does all of it, blindness and the id check included; never run a read in a
thread, and never use the thread that wrote the document as a reader. It never
runs on a ship pull request. "Review" stays a pull request's word.

Two briefs, kept in `scripts/second-view.d/`: `critique` (what is wrong,
missing or unproven in a finished document) and `take` (an approach to a raw
idea, its main risk and what to check first).

## On the owner's phrase

"Second view on <thing>": echo it in one line ("Second view on #88's spec:
critique by Claude and Codex"), then [run it](#running-it) with `--routed
owner`. "With Grok too" adds `--third <instance>`, an instance id from the
[quota read](#running-it) whose driver is grok; a third reader runs only when
the owner names one, and a three-read view stays out of the
[trial](#the-trial). A finished document takes `critique`; an idea the owner
describes takes `take`, its words written to the document file.

`--key` names the document: `<owner/name>#<n>` for an issue or PR,
`<owner/name>:<path>` for a file, `idea:<slug>` for an idea (its words go to a
file in the state directory, with this skill's own repo as `--repo`).

## The automatic view

Whenever a status block lists a task under `Finished`, run
`scripts/second-view.sh due --ledger <ledger> --fleet <fleet> --quota <file>`
on this wake's quota read. It answers `due`, the settled `design` tasks whose
`Result:` links a spec or an ADR draft that has had no view yet, each with its
`key`, `link`, `label` and `on` (the issue or PR to comment on, or null), and
`skipped`, the ones it will not read now, each with its reason: `no codex
instance`, `codex unavailable`, `behind pace` (all about Codex), `no claude
reader`, or the reason `route` gives for an instance it skips, such as `weekly
under the weekly reserve 0.05` or `5 hour bucket under the 5 hour floor 0.1`.
An instance is judged on the weekly bucket of its design model, as routing
does, so Claude's `week-opus` spent skips it though its `week` has headroom.
Run each `due` row with its `key`, `label` and `on`, `--brief critique
--routed route`. Say nothing about a `skipped` row: the script counted it, and
it is never queued or asked about. A document gets one automatic view, keyed by
its issue or path: any line in the trial table for a key, a failed or skipped
one included, bars it from the automatic view for good. A later edit gets
another only on the owner's phrase.

## Running it

1. Write the document to a file: an issue or PR body with `gh api
   repos/<owner/name>/issues/<n> --jq .body`, a file at its branch with `gh api
   repos/<owner/name>/contents/<path>?ref=<branch> -H 'Accept:
   application/vnd.github.raw'`. For a `due` row, fetch its `link`, never
   `on`'s body: for a `/blob/` link, `<path>` is the row's `key` after `:` and
   `<branch>` is what the link holds between `blob/` and that path.
2. Run `scripts/second-view.sh run --doc <file> --label <what it is> --brief
   critique|take --key <key> --repo <the repo's T3 project root on this
   machine, from t3_project_list> --ledger <ledger> --fleet <fleet> --quota
   <file>`, `<file>` the `--save` file of this wake's `quota.sh`
   (`super-agent/quota.json`, SKILL.md Routing step 1). Add `--on
   <owner/name>#<n>`: the row's `on` when set (an automatic view), else the
   issue or PR that holds the document. Run it with Bash `run_in_background:
   true`: each read may take 15 minutes. With no `--on` the comparison lands as
   a file under the ledger's directory.
3. Exit 0 settles a ledger entry with no thread, `task:second-view-<n>`, which
   the next status block lists once under `Finished` with the comment's link.
   Any other exit: say its `error` in one chat line. Most post nothing, but an
   error that says the view "is posted" means the comment is already up, and
   "may be posted" means look on the issue or PR before running it again. A view
   the owner asked for that cannot run gets that one line too, never a need.

Nobody revises the document unasked: the comparison is the answer.

## Take B3

"Take B3" in this thread: run `scripts/second-view.sh take B3 --ledger
<ledger>` (`--view <n>` when the owner names an older view), which records the
point in the trial table with its section. When it answers `recorded: false`,
say why in one chat line: the view is outside the trial (`not in the trial`) or
the point was already taken (`already taken`), and stop there. Otherwise make
the point work: a [step-in](step-ins.md) into the thread that holds the
document, or a one-off task ([tasks](tasks.md)) when none does.

## The trial

The trial is the first 8 second views with exactly two reads (A and B), or 6
weeks. A view that ended with one read is posted marked "one view only" and
kept in the table as one line marked out of the trial, so its key is not read
again; it changes neither the trial output nor the scorecard. A three-read view
stays out too.
`scripts/second-view.sh trial --ledger <ledger>` prints each view's points per
section, points taken per section and weekly quota points spent per vendor; the
scorecard reads taken points per view by section from it. Once `ended` is true,
record an [ask-first](../SKILL.md#escalation) need recommending one outcome:

- at least 4 taken points from Only B (Codex, or Grok standing in): keep the
  automatic view;
- taken points mostly from Only A (Claude): drop B from the automatic view and
  keep a fresh-context Claude read alone;
- fewer than 2 taken points overall: delete the automatic view and keep the
  owner's phrase;
- none of these: give the numbers and ask which outcome.
