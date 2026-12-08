# The wake's actions

## Contents

- [settle](#settle)
- [cleanup](#cleanup)
- [verify](#verify)
- [escalate](#escalate)
- [Merge-gate holds](#merge-gate-holds)
- [parents_done](#parents_done)
- [launching](#launching)
- [A thread that dies at launch](#a-thread-that-dies-at-launch)

`scripts/` is under this skill's base directory. Reconcile marks an entry
`cleanup_owed` when it settles or closes and a ship entry `verify_owed` when it
first reaches `merged` or `settled` with a merged PR; the rows below stay until
the field is cleared (the wake command clears `cleanup_owed` for the rows it
finishes) or a need is recorded ([watching](watching.md#the-wakes-actions)).
The wake command (`wake.sh`) does the rows it can first and leaves the rest in
its `summary`.

## settle

The wake command tidied an ended entry and cleared its `cleanup_owed`: its
worktree removed, or kept with worktree.sh's reason in the row's `kept` (it
posts nothing, as in cleanup's step 3), or none held. What is left is a T3 call
only you have. Do cleanup's steps 1 and 2 for the row's `thread`. A helper still
running is left as it is: no row returns for it.

## cleanup

An entry ended and its thread and worktree are yours to close. The wake command
leaves this row when the entry is on another machine, its thread is still
running or cannot be read, or its key has an open need. Per row:

1. Settle the thread with `t3_thread_organize` action `settle` on its `thread`
   (and `environment_id`), skipping that call when its status is already
   `settled`. Of kind `task`, its `Finished` row already said its outcome. Of
   kind `triage`, the row's `outcome` (`ready`, `parent`, `closed`,
   `needs-info` or `none`) is read from GitHub: only `none` records a need
   naming the gap, with `--reason triage`; `null` means the read failed (an
   `issue-unreadable` row in the answer's `errors` names the key), so read the
   issue with `gh api repos/<owner/name>/issues/<n>` and apply the same test.
   Go on either way.
2. Settle the threads the entry's thread started (its helper and review
   threads): `t3_thread_list` with `includeSubagents` and the entry's
   `environment_id`, each row whose `parentThreadId` is the entry's thread.
   Settle each one at rest (status not `running` or `waiting`, not already
   `settled`) the same way, once. Read nothing of it and send it nothing. With
   one still running, skip steps 3 and 4: the row stays, so a later wake
   settles it.
3. Run `scripts/worktree.sh remove --ledger <ledger> <key>` (a remote entry:
   [remote](remote.md)); a `task` entry holding no worktree has nothing to
   remove. A `kept: true` result posts nothing; on a refusal (exit 1) record a
   need with `--reason cleanup` and skip step 4, so the row stays. Add
   `--delete-branch` only when the owner asked to delete the branch: it deletes
   a merged PR's local branch after the worktree goes, and never otherwise.
4. Run `scripts/ledger.sh --ledger <ledger> set <key> cleanup_owed false`.

A settled entry is unwatched: a message to its thread goes unseen.

## verify

A ship PR merged. Check it (the row's `pr`) against the issue's acceptance
criteria, then `ledger.sh --ledger <ledger> set <key> verify_owed false`. Unmet:
record a need naming the gap first, with `--reason verify` (the PR merged, so
the owner decides, not the thread). A row in stage `merged` waits for its thread
to rest, which settles it; do the check now.

## escalate

These holds are the owner's to decide. Most reach you as an `escalate` row or a
`launch` refusal; a design or scope fork, as a supervised thread's own stop:

- a permission hold on a supervised thread: you cannot approve one
  (`t3_pending_request` cannot), so its need (`--reason permission-hold`) is
  answered in its thread, your recommendation its why;
- a merge-gate hold no standing waiver or ruling matches, when
  the fleet file's `merge_gate_ruler` is `owner` (its default);
- a design or scope fork the supervised thread cannot settle;
- a disagreement between the ledger and T3 or GitHub that reconcile does not
  resolve, a `thread-mismatch` included;
- a launch whose route answers `ask: true`, a raise from rung 3 or a hard
  finding included;
- a supervised thread at rung 3 of the stall ladder whose ticket's premise or
  scope is the problem;
- a ticket whose labels name no owner skill, or whose repo has no T3 project
  on any machine that fits;
- a ship launch answering `stale_ship`: the repo's installed ship
  (`detail.installed`) is below `detail.minimum`, so its threads would wait
  without the waiting line; the owner refreshes the repo's skills first, and
  the ticket launches after.

Placement `waiting` and a same-repo wait are not escalations.

Only the owner can unblock an `escalate` row. Record one need per row with
`ledger.sh need` (SKILL.md, Escalation format), adding `--reason <the row's
reason>`: it silences that row only, so a later cause on the entry still prints.
By `reason`:

- `permission-hold` (`detail` the held requests): `--answer-in` the thread's
  link, the held call in the action, your recommendation in `--why`; a held
  thread is not a stall.
- `fault` (`detail` the error kind): see [stall ladder](stall-ladder.md#errors).
- `stall-cap`: the entry is at rest at 3 stalls. A `stalled` row may print on
  the same wake: run rung 3 of the [stall ladder](stall-ladder.md) first, or
  judge it does not apply, then record the need.
- `pr-closed`, `issue-closed`: the ticket ended without a merge; name the
  reason. The row stays until the entry's `cleanup_owed` is cleared.
- `owner-steered`: the owner spoke last in the thread and it has rested a
  window; ask the owner "watch or take?", send nothing into it, and record the
  need (`--reason owner-steered`): the row prints until you do
  ([handing over](handing-over.md#owner-steered)).
- `owner-run`: the owner took the thread 3 days ago; ask "watch or drop?". It
  prints once.
- `need-answered` (`detail` the option the owner picked, or `other: <their
  words>`): the owner answered a [need thread](status-block.md#need-threads),
  and the script recorded it as a ruling. Carry out that option as if the owner
  had typed it, then `ledger.sh --ledger <ledger> unneed <key>`: the row prints
  until you do. No new need.
- `need-thread-cleanup` (`thread` the need thread): the need thread closed,
  because the owner answered it or the pinned thread, `back` or `unneed` ran,
  or the reminder or the fallback replaced it. Answer its pending question, if
  any, as "answered elsewhere" (`t3_pending_request`), then settle it with
  `t3_thread_organize` action `settle` on `thread`. The row prints until the
  thread reads settled with nothing pending. No need.
- `launch` (`detail.launch` what happened), from the wake command:
  - `remote`: placed on `detail.machine`, which the T3 CLI cannot start.
    Launch it yourself (SKILL.md step 1); no need.
  - `record-failed`: a thread started (`detail.thread`) with its entry
    unbound. Bind it with `launch.sh record --launch <detail.launch_file>
    --thread <detail.thread> --ledger <ledger>`; only if that fails, record a
    need with `--reason launch`.
  - `start-failed` (the entry dropped, its row put back) and any other launch
    reason (`error` when launch names none): record the need, its `--why`
    `detail.error`, else `detail.launch` with `detail.detail`.
- `no-project`, `no-instance`, `no-owner-skill`, `stale-ship`, from the wake
  command's launch of a ready row (`detail.launch` launch's reason):
  record the need as for that launch refusal. The row stays queued, and the wake
  command does not try it again while its need is open.
- `cleanup`, from the wake command: `worktree.sh remove` refused (`detail` its
  answer): record the need; the cleanup stays owed.
- `needs-owner` (`detail` the question): a one-off task ended on `Needs owner:`
  ([tasks](tasks.md#how-a-task-ends)). Record the need, the question its
  `--why`, its options when the question offers some, else `--answer-in` the
  thread's link.

## Merge-gate holds

A run at rest on a merge-gate hold gets the gate-hold
[step-in](step-ins.md#the-step-ins) when a standing waiver in the fleet file
or a ruling scoped to its repo (`ledger.sh --ledger <ledger> scoped --repo
<owner/name>`) matches the hold: quote it, and tell the run to record it with
`.claude/skills/ship-run/scripts/run-file.sh gate admit waiver --ruling
'<the quote>' --head <head> --issue <issue>`, each `'` in the quote
written `'\''`, then merge through
`.claude/skills/ship-run/scripts/merge.sh`, each its own command from the
worktree root, and name the waiver in its PR body. The run admits a waiver or
ruling you send only where its own profile names you
([setup](setup.md#fleet-keys-the-owner-sets)); a run that still holds is a
need with `--reason merge-gate`. A hold none matches follows the fleet file's
`merge_gate_ruler`. `owner` (the default, and a fleet file without the key):
record a need with `--reason merge-gate`, its options to merge, rework or hold
([a need](status-block.md#a-need)). `super-agent`: you rule on the hold,
record it with `ledger.sh ruling`, tell the run in its thread as the gate-hold
step-in, and say it in the next status block. A ruling you cannot defend is
the owner's: record a need with `--reason merge-gate`.

A hold on a failure the PR did not cause (a red check on the base, a script the
PR never touched) is never waived, whichever way the ruler is set, and no
ruling or run may waive it. Per hold:

1. File the failure as its own issue, ordered before the ticket
   ([lessons](lessons.md)), and put it first on the waiting list (`ledger.sh
   --ledger <ledger> wait <its key> --reason failure --order 0`); a ticket with
   no thread yet waits behind it (`ledger.sh --ledger <ledger> wait <key>
   --reason failure --after <its key>`).
2. The held ticket's PR stays unmerged, its entry open and watched; tell its run
   in its thread to wait for that fix.
3. When reconcile shows the fix's entry `merged`, tell the run to re-run the
   gate.

## parents_done

An open parent issue whose sub-issues are all closed, listed once per parent
(the ledger keeps `parents_offered`). Close it yourself, without asking (owner
ruling 2026-11-13), with `gh api -X PATCH repos/<owner/name>/issues/<n> -f
state=closed -f state_reason=completed`, verify `state` closed by REST, and say
it in one chat line, key and title.

## launching

A row for a launch this turn made is in flight: finish its launch and `record`,
and act on the row no further. Otherwise it is an entry `launch` wrote at stage
`launching` that no `record` bound a thread to: the turn ended between `launch`
and `record`, or `t3_thread_launch` failed. Find its thread with
`t3_thread_list` by the launch file's `args.title`; found, run `launch.sh record
--launch <launch file> --thread <id> --ledger <ledger>`. With none, launch the
ticket again: the new launch replaces the entry. The entry still takes its
machine's slot until one of these settles it.

## A thread that dies at launch

A launched thread that fails at once with the organisation-disabled message
(`Your organization has disabled Claude subscription access`) or T3's
`Provider is not authenticated.` is recorded with `scripts/fleet.sh --fleet
<fleet> auth-failed <instance id> "<the message>"`, so route skips that instance
for 24 hours. The `<instance id>` is the launch answer's `record.instance_id`,
or the ledger entry's `instance_id`. Then launch the ticket again: route picks
another instance.
