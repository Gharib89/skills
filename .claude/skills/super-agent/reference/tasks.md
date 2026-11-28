# Tasks

## Contents

- [What the pinned thread answers](#what-the-pinned-thread-answers)
- [Launching a task](#launching-a-task)
- [How a task ends](#how-a-task-ends)
- [An adopted task thread](#an-adopted-task-thread)

`scripts/` is under this skill's base directory. A **task** is any thread that
is no ticket's: a **one-off task** does one bounded job and ends on its own
`Result:` line; an **interactive task** (a grill) waits on the owner by design
and leaves only on the owner's "Drop".

## What the pinned thread answers

Answer in this thread only what your own record holds: the ledger, the status
block and the GitHub state of the entries. Anything that needs new reading,
research, a test or a change is a one-off task, whatever its size: a secret
rotation, a dotfile edit, a deploy, a question about code you have not read.
Only an asked machine check runs inline.

The owner asks in plain words. "Run", "research", "test" or "deploy X" is a
one-off task; "grill me on X" is an interactive one. Echo what you understood
in one line, naming the skill that runs it or that none does ("Task
deploy-dashboard, no skill: deploy the dashboard to the dev host"), then launch
it.

## Launching a task

A `text` job skips this section: run it headless ([text jobs](text-jobs.md)).

`scripts/launch.sh task <slug> --ask '<the ask>' --fleet <fleet> --ledger
<ledger> --quota <file> --machine <this machine's fleet key> --job <kind>
--skill <name> --out <launch file>`, `<slug>` a short name in letters,
digits, `.`, `_` and `-`, `--skill` naming the skill that runs it
(`scripts/skills.sh` lists them), or `--no-skill` in its place when none
does: with neither it answers `no_skill_choice`, since a hand-written ask never
stands in for an owner skill. Add `--repo <owner/name>` when the work belongs to
a repo, `--interactive` for a grill (`--skill` naming a grill skill sets it),
and the placement flags a ticket takes (`--gpu`, `--account`, `--area` with a
repo, `--exclude`). It claims nothing and reads no issue, routes the task by its
`--job` (the job kind you judge from the ask: `code`, `triage`, `research`,
`review`, `text` or `design`; a `code` task routes as an M, and with no `--job`
it answers `no_job`) and records it at `launching`. Act on its answer as on
a ticket's (step 1 of the loop): `ask` and `no_instance` the same way; `launch:
true` goes to `t3_thread_launch` and `launch.sh record --launch <launch file>
--thread <id> --ledger <ledger>`.

- A one-off task is placed as a ticket is: it takes a slot and honours pins.
  When nothing fits it answers `waiting`, and the ledger holds a `task:<slug>`
  waiting row carrying its ask, repo, skill, job kind and placement flags
  (`gpu`, `account`, `areas`, `exclude`). Reconcile lists that row in `ready`
  on every wake: relaunch it with `launch.sh task` and the row's values, each
  placement field as its flag, and `--job` judged from the ask on a row written
  before rows carried `job`; an answer of `waiting` again leaves it waiting.
- An interactive task takes no slot and runs on this machine.
- With `--repo` the thread works in a worktree on `task/<slug>`; with none it
  runs in a scratch folder (`args.scratch`), and `needs` is empty.

## How a task ends

A one-off task's launch message ends with the contract line
(`sa_task_contract`, `scripts/lib/task.sh`): its final message's last line is
`Result: <one line> <link>` (the link to what it produced; findings go in a
file in the repo or the scratch folder), or `Needs owner: <question>`. A list
marker, backticks or bold around the label still count; a bare `Result:` with
nothing after it does not.
Reconcile reads that line once the thread has run and rests:

- `Result:` settles the entry. The next status block prints it once in the
  `Finished` row, `task:<slug>: <result>`, its link pointing at what the task
  produced. Its cleanup row follows as for any settled entry.
- `Needs owner:` leaves it at rest with no stall and raises one `needs-owner`
  escalate row ([wake-actions](wake-actions.md#escalate)); the owner's answer
  goes into the thread as the need's step-in.
- Any other last line is a rest like a ticket's, and counts a stall: climb the
  stall ladder. Its rung 3 is `launch.sh task` with the first launch's flags
  plus `--raise`, then `launch.sh record --launch <launch file> --rethread
  --thread <id> --ledger <ledger>`.

An interactive task carries no contract line: it is never settled on its rest
and counts no stall.

## An adopted task thread

Pass `--interactive` to `ledger.sh adopt` for a thread that waits on the owner
by design (a grill): `adopt` does not infer it, and such a thread gets no
step-in. A one-off task thread you adopt never got the contract line.
`ledger.sh adopt` answers it as `step_in` for a new non-interactive task
entry: send it once
with `t3_thread_send`, as the adoption step-in
([step-ins](step-ins.md#the-step-ins)). A re-adopt of a thread the ledger
holds (`existing: true`), a ship or triage thread and an interactive task
answer none.
