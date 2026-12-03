# Phase 7: a bounded, best-effort pass per reviewer

## Contents

- [The round](#the-round)
- [Reading a round](#reading-a-round)
- [Triage, fix, reply](#triage-fix-reply)
- [The exit](#the-exit)

The review gate is phase 4's self-review plus green CI; the reviewers under the
profile's `## Reviewers` are a second pair of eyes on top of it. So phase 7 is
best-effort: ask each reviewer for a round, wait a bounded time, triage whatever
landed, and report. A reviewer that answers nothing costs one
bounded wait, not an investigation. Zero reviewers: skip the phase. Every
reviewer whose `Fallback-for:` reads `None.` goes first; a fallback is driven
when its primary exits `not reviewed` (`inline lane` aside), is capped with
findings or stops `not landed`
([Fallbacks](review-unconverged.md#fallbacks)). A reviewer
re-reads the **whole PR** each round: treat each round as a fresh read of the
committed tree. [review-loop-examples.md](review-loop-examples.md) maps real
reviewers onto this loop.

## The round

The block's `Trigger:` fixes how a round starts; the brand fixes nothing.

- **`on-request`**: `request-review <pr> --reviewer <name>`, then poll with no
  `--since`, since `poll-pr` asks the host when the request was made; on Azure
  DevOps, which records none, pass `--since` its `requested_at`. The block's
  `Request:` picks the transport (the host's own request call, or a PR comment
  of the phrase for a reviewer a comment triggers), and `request-review`
  confirms the request queued; one it cannot confirm exits 1 (`never-queued`),
  a `Quota-check:` decline exits 3 (`quota`, nothing posted): `not reviewed`
  each, with no poll.
  Under the host's own request call, round 1 first polls `--since` `open-pr
  --verify`'s `created_at` at `--timeout 0`: a round the host opened unbidden
  with the PR (a Copilot ruleset, `review_on_push: false`) that has landed is
  round 1, and the request is sent only where none has.
- **`auto-once`**: nothing to request; poll once with `--since` `open-pr
  --verify`'s `created_at`.
- **`on-push`**: every push earns a round; poll with no `--since`, which counts
  a round only on the current head.

Per round: start it, `poll-pr <pr> --reviewer <name> [--since <iso>] --brief`,
inline or in the background, triage what landed, push the fixes once, reply.
A `status: pending` answer is no closed window: resume it with its `--cursor`
([mechanics.md](mechanics.md#waits-past-540-s) has the cap). The next round
starts only while the latest round's fixes changed the tree, the **fix-only
diff** (the commits pushed since the last head a reviewer read) classifies
`code` or `infra` under [phase 2's
classes](implement.md#phase-2-classify-then-implement-test-first), its
when-in-doubt rule included, and `Cap:` has rounds left. Here a fix-only diff
touching a file an agent executes as instructions (a skill's `SKILL.md` or its
reference files, `CLAUDE.md`, `AGENTS.md`, a rules file) is `code`, though phase
2 files it under `docs`: a fix to it changes behaviour. Any other `docs`
fix-only diff is **docs-only** and ends the host loop, because another round
would buy wording nits. The poll takes its bound from the block; a window that
closes with `not_reviewed` set is read per [A window that closes with no
round](review-unconverged.md#a-window-that-closes-with-no-round).

A `conflict` closes the window with `not_reviewed` null, which says nothing
about the reviewer: resolve it (phase 8) and poll again.

**`Cap:`** is the budget on rounds ship starts: a number, or `None.` for an
uncapped loop; `auto-once` delivers one round whatever it reads, and under
`on-push` the number ends ship's engagement while the reviewer may carry on. A
round at the cap is dispositioned in full and ends the loop; say whether it was
still landing real findings, which tells the human whether the budget was
right. Small lane: at most one requested round; inline lane: none, or that one
with `--review` ([small-lane.md](small-lane.md#the-inline-lane)). A lint or
flake fix after the loop ends earns no new request; an on-push reviewer re-reads
it on its own, so disposition that round, which opens no further one. Where that
round's dispositions change no file, append a new `Stop: <reviewer>: tree
unchanged at <sha>`, `<sha>` that round's `commit_id`, which covers the PR head
again when the round read it; otherwise the clean gate holds on the old stop and
the human decides.

**The cap round, a docs-only round and a not-landed primary's last round each
get a local review before the merge gate** when their fixes changed the tree:
read [review-unconverged.md](review-unconverged.md#the-local-review) for it.

## Reading a round

`poll-pr` returns the reviewer's rounds, each graded `substantive`, threads with
resolved state, `landed_by` naming the rule that admitted a round, `refused_by`
a quota or rate-limit notice, or a native reviewer's reply, admitted in its
place, `reviewer_run` for a comment transport, `reviewer_blocked` a quota
notice the rule did not admit (cite it on the `## Review` line, never as the
reason), and `not_reviewed`, the cause the poll observed where no round was
admitted.

- **`--brief` is how a round is read**: one `rounds[]` row per round, its body
  stripped of HTML and cut to the lead line, the `Findings:` line and the
  finding items, the ones inside a `<details>` block included, so a `Findings:
  None` round can still carry a `Previously missed` item; and one row per OPEN
  thread, the run's own replies dropped: `id`, `path`, `resolved`, `replied`
  and `lead`, its first comment's text. A thread row has no `body`: under
  `--full` its `lead` is the whole comment. `--brief --full open` returns every
  round and every open thread whole.
- **A body or `lead` ending `...[truncated]` has not been read.** Re-poll with
  `--brief --full <id>` for that round or thread before triage. Pass every id
  you will triage in one comma-separated `--full` list, so each thread is read
  whole.
- **Findings live in the body as well as in threads**, and a reviewer's reply to
  one thread posts as a bodiless review row that looks like the next round
  arriving: only `substantive: true` counts.
- **The since rule needs a timed round.** An Azure DevOps vote carries no time,
  so a reviewer whose only signal is a vote reads `silent` under it; its
  threads are stamped and land normally.
- **A comment transport's window is its status source**: the workflow run
  `Workflow:` names, held open while the run is going, or, under `Workflow:
  native codex`, Codex's own status on the PR, reported on `reviewer_run` in
  the run's shape. Run no `update-pr-title` between a workflow request and its
  poll: the run is matched by the PR's title. A clean Codex round is a landed
  round with no threads.
- **Write a comment-transport phrase without its `@` everywhere but the
  request**: `open-pr`, `update-pr-body`, `comment-pr` and `reply-thread`
  refuse the phrase itself, since a stray one starts a round or a Codex task
  no poll is waiting for.
- **Exit 1 beside a landed round is still the answer.** A non-null
  `landed_by` with `done: false` and no `status` is triaged like any other; the
  brief's `pending_checks` names the checks still pending when the window
  closed, and `stale: true` says the host still showed another head than the
  expected one; a round the since rule landed stands even so.

## Triage, fix, reply

- **Triage, don't apply**, at the judgment tier, with [phase 4's definition and
  its two rejection rails](implement.md#phase-4-triage-and-depth-checks). Check
  the reviewer's `Instructions:` file when a finding contradicts it, and cite it
  when declining.
- **Batch fixes into one push per round.** A fix to a rule goes to every copy of
  that rule in the same batch: grep the phrase before you push and read each
  hunk back. Before the push, cut every line of this round's changes no
  finding's fix or test needs. Prove the fix with its targeted test nodes plus
  the repo's edit rung, the per-file check its harness runs after each edit
  (`check.sh edit <file>...`), over the files it touched, or the local gate
  where the repo has no harness; a fix carrying a test is also proven red with
  `--fix <fix commit>` ([evidence-lines.md](evidence-lines.md)). The local gate
  is not re-run per round: the merge gate's [final head's
  gate](merge-gate.md#attended-post-then-wait) covers it, never run while a
  `code-review` is out.
- **Reply in the thread**: `reply-thread <pr> <thread> --body-file` for every
  `replied: false` thread, `fixed in <sha>` or the decline and its reason. Once
  every thread carries a reply, run the block's `Resolve:` per thread; `Resolve:
  None.` means the findings are answered with `comment-pr`, which also answers a
  body finding with no thread. A finding about the PR body is fixed through the
  writes [pr-body.md](pr-body.md) names. A reply or comment the run posted that
  proves wrong is corrected by a new one through the mechanic that posted it
  (`reply-thread` in the same thread, `comment-pr` or `comment-issue`), opening
  `Correction:` and naming what the earlier one got wrong. No mechanic edits or
  deletes a posted comment, so the run never edits one by hand (a direct REST or
  `gh api` PATCH), even when asked for an in-place fix: the correction answers
  that ask and keeps what the run first claimed on record. With the correction,
  a `## Review` line repeating the wrong claim is rewritten through
  `update-pr-body`, and a wrong Evidence line is answered by a `run-file note
  Evidence` line opening `Correction:`.
- **A finding outside the PR's scope that merits an issue is filed by a real
  `file-issue` call in this round**, `--outside-scope "<reason>"` when it cites
  a path the PR changes, per [phase 2's adjacent
  finds](implement.md#phase-2-adjacent-finds): the thread reply and the `##
  Review` line name the issue from the call's answer.
- **Write each round to the Run file as you disposition it**
  (`run-file note Evidence "<line>" --issue <issue>`, one call per line), one
  line per finding with its disposition, one per round whose
  `reviewer_run.denied` is numeric, with the run URL, and, after the push, the
  round's `Round:` line (formats under [The exit](#the-exit)): the `## Review`
  line is read from them.

## The exit

Each reviewer leaves `Round: <reviewer> <n>: <text>` per round and one `Stop:`
line in the Run file (`run-file note`); `run-file close 7` refuses a missing or
misshapen one. `<text>` is the round's outcome, ending with `git diff
--shortstat <head the round read>..HEAD` after its push, or `no change`.

**A stop's `<sha>` is the round's `commit_id`** off its `rounds[]` row, the
commit the host says it reviewed: the since rule lands a round on any head, so
a round covers its `commit_id` and any clean base merge onto it. A null
`commit_id` is evidence for triage, never coverage: stop `no reviewed commit`
for `tree unchanged`, a bare `cap` for `cap at <sha>`.

A finding this run declined, raised again, earns no `tree unchanged`: fix it,
or open the round's text with `re-raised declined: <the finding>` and stop on
`cap at <sha>`, for the human at the merge gate.

| Reason | When | Line | Fallback | `gate clean` |
|---|---|---|---|---|
| tree unchanged | The last dispositioned round changed no file, even at `Cap:` | `Stop: <r>: tree unchanged at <sha>` | no | clears while `<sha>` covers the head |
| no reviewed commit | As above, its `commit_id` null | `Stop: <r>: no reviewed commit` | no | holds |
| cap | `Cap:` spent, a docs-only fix ended the loop, or a re-raised decline | `Stop: <r>: cap at <sha>` | spent `Cap:` only | holds unless its fallback settled (spent `Cap:`) or a `Docs-only:` review covers the head (docs-only end) |
| not landed | A round changed the tree, then the next did not land | `Stop: <r>: not landed` | yes | holds unless the fallback settled |
| not reviewed | No round dispositioned, or its threads `unreachable`: triage it off its body, answer with `comment-pr`, keep its `Round:` | `Stop: <r>: not reviewed: <cause>` | yes | holds unless the fallback settled |
| small lane | The lane's one round changed the tree | `Stop: <r>: small lane` | no | holds |
| inline lane | The lane requested no round | `Stop: <r>: inline lane` | no | clears for `on-request` in an inline run |
| auto-once | The round on PR open changed the tree | `Stop: <r>: auto-once` | no | holds |
| not invoked | A fallback whose primary stopped neither `not reviewed`, `not landed` nor on a spent `Cap:` | `Stop: <r>: not invoked: <primary> reviewed` | n/a | clears |

The exit word opens the reviewer's `## Review` line and its merge-summary
line: `reviewed` once a round landed and was dispositioned, `not reviewed:
<cause>` when none was, or `not invoked: <primary> reviewed`. `<cause>` is
`not_reviewed` off the last poll (`scripts/poll-pr.sh` lists each;
`still-running` and `stale-head` carry their URL to the merge gate),
`never-queued` or `quota` off `request-review`'s exit 1 or 3, or `inline
lane`, never one you infer. Then what the rounds found and became of, from the
Run file, plus a local review's finds, a fallback's reason, a later round that
did not land, and the summed `reviewer_run.denied` with each non-zero round's
URL; past three lines it [folds](pr-body-collapse.md#collapsing-long-sections).
`not reviewed` proceeds on green CI. A `Gating: yes` reviewer's declined
finding exits `reviewed` and leaves `Override: <reviewer>: <finding>,
<evidence>` in the Run file: it holds `gate clean`, and the merge summary cites
it.

At exit, from the Run file, rewrite each grown section with `update-pr-body <pr>
--section <name> --body-file <path>`, rebuilt entire: `"Special things to
note"` for a grown deviations log, `"Needs attention"` for an issue filed or
linked or a Ship defect or note, `"Change outline"` where `read-pr`'s
`outline_missing` is non-empty or the change's shape moved, and `Review` last.
Then fix a title type off the recorded `Grade:` with `update-pr-title`, and
`read-pr` reads everything back.
