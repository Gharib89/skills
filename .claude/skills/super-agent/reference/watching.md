# Watching and reconciling

What `watch.sh` and `reconcile.sh` count as a change or a stall. Their `--help`
lists the fields; this file holds the rules behind them.

## Contents

- [Watch](#watch)
- [The wake timer](#the-wake-timer)
- [The wake's actions](#the-wakes-actions)
- [Settling a triage entry](#settling-a-triage-entry)
- [Settling a task entry](#settling-a-task-entry)
- [Unqueued issues](#unqueued-issues)
- [Stalls](#stalls)

## Watch

- Three things wake the pinned thread: a message into it (the watcher's
  `Watcher:` line, the wake timer's line), a bound schedule (on time) and a
  background shell's exit (about 5 s later). A supervised thread finishing
  wakes nothing, nor does its permission hold (all measured 2026-11-06).
- The wake command starts the watcher only when `watch.sh --ledger <ledger>
  --owed` answers `watcher`: as a transient `systemd-run --user` unit, with no
  timeout and `--wake <own thread>`, so its exit sends this thread `Watcher:
  <event> on <key>. Run the wake command.` A unit, because T3 stops the
  thread's systemd scope when it parks the session between turns, which kills
  every process in it, a `setsid` child too (measured 2026-12-08); a unit runs
  outside that scope. Its stdout and stderr are appended to
  `<ledger>.watch.log`, the first place to look when a watcher is gone with no
  `Watcher:` line.
- It exits only on a changed row or an owed action. On `checks-finished`,
  `pr-opened`, `stall-window` or `owner-run-due` it runs reconcile itself and
  exits only when that answer changed something (a stall below the cap moves no
  row); its `Watcher:` line names the event, and the wake command's answer
  carries the change. Otherwise that reconcile moved the baseline and it keeps
  watching.
- A finished run is reported only if it is still at rest `--recheck` seconds
  later (default 90): a run awaiting its own subagent restarts.
- `stall-window` is an entry at rest with no new run for `--stall-window`
  seconds (default 900); a rest on the waiting line takes the wait window
  instead (below).
- `owner-run-due` is an owner-run entry (ticket or task) 3 days into the
  owner's hands and not yet reminded: the wake whose reconcile lists the one
  `owner-run` row ("watch or drop?") and stamps `owner_run_reminded`, so it
  wakes once. It needs no linked machine.
- It re-reads the ledger each poll, and skips an entry `reconcile` has not
  observed yet (`unobserved`).
- A remote entry (an `environment_id`) is read on its machine over SSH, one
  call per machine per poll, and wakes for every reason a local entry does.
  While its machine cannot be read, it is watched from GitHub alone, found by
  its branch: `pr-opened`, `checks-finished` (the checks on its head went from
  none or pending to done), `pr-merged` and `pr-closed`. Past 5 minutes unread
  the watcher exits once with `machine-unreadable`
  ([remote](remote.md#errors)).
- A thread T3 reports `waiting` (its turn ended on a background task it awaits
  through `t3_background_wait`) is running: no `run-finished`, no
  `stall-window`, no stall, however long it waits. Reconcile reads it the same
  way.
- A thread at rest whose last message ends on the waiting line
  (`Waiting on my own background work.`, set by ship's run contract, or for a
  triage thread by the contract line its launch message carries) is still
  working: it raises no `run-finished` event and gains no stall until the wait
  window (`--wait-window`, default 7200 s) has passed since the thread rested
  (its `updatedAt`), then the rest counts like any other. Reconcile reads it
  the same way, as `running`.
- A thread at rest on a usage-limit line (`... limit · resets 6:10pm
  (Africa/Cairo)`) is read the same way, with the reset in place of the rest: no
  `run-finished` and no stall until the reset plus the stall window, since T3
  resumes it at the reset by itself
  ([stall ladder](stall-ladder.md#a-usage-limit-stop)).
- A PR that merges while its thread still runs (or waits on the line) raises
  one `pr-merged` event, when the thread rests or `--stall-window` seconds have
  passed since the merge, whichever comes first. Past the window with the
  thread still working, its later rest raises `run-finished` once more, which
  settles the entry. A `pr-merged` read from GitHub alone, its machine
  unreadable, is not held: its thread fields are stale.
- One watcher runs per ledger: a second start returns at once, exit 0, naming
  the one `running`, and starts nothing.
- While the owner is away or in off hours
  ([away](status-block.md#away-and-off-hours)) it exits at once only for a
  permission hold, a run finished at its merge gate, a fault, or a reconcile
  that raised a blocking need, escalated, stalled, or moved a ready row. Any
  other change is held: it keeps watching and exits once with `held` when
  `--hold` seconds (default 3600) have passed since the first held change, or
  at once when the owner is present again.

## The wake timer

A dead turn (a limit stop, an auth error) or a host restart that cancelled the
watcher wakes nothing in the loop. `wake-timer.sh`, a systemd user timer every
5 minutes with no model, covers it; its `--help` has the rules:

- While `watch.sh --ledger <ledger> --owed` says a watcher is owed and the
  super agent's own thread is idle, it sends the thread `Wake timer: no watcher
  is running. Run the wake command.` A running thread is the watch
  guard's; a limit stop is held until its reset plus 10 minutes.
- The fleet file's `notify`, `{"command": <shell text>, "delay": <whole
  seconds, 600 when unset>}`, runs once per outage, with `SA_NOTIFY_MESSAGE`
  set: on a failed send, no reconcile within the delay, or a permission request
  waiting 10 minutes. The desktop notifier stands in when T3 does not answer.
- Each tick ends by running the due [recurring checks](checks.md#when-it-fires),
  after its wake or notify, so a slow check never delays one.
- `guard.sh --install` prints the unit files; installing them is the owner's.

## The wake's actions

`reconcile` marks an entry `cleanup_owed` when it settles or closes, and a ship
entry `verify_owed` when it first reaches `merged` or `settled` with a merged
PR (an entry settled before these fields existed has neither, so no row). Its
`cleanup`, `verify` and `escalate` rows stay in every answer until the field
is cleared (the wake command clears `cleanup_owed` for the rows it finishes)
or, for `escalate`, a need is recorded:
[wake-actions](wake-actions.md) holds each row's steps. The wake command
(`wake.sh`) runs reconcile, does the cleanup and launch rows it can, and starts
the watcher. `ledger set` refuses `stage`: reconcile
moves it, and `add` and `rethread` start it at `launched` (`launch` writes
`add --launching`, stage `launching`, before its thread exists); `rethread`
clears both owed fields.

## Settling a triage entry

- A `--kind triage` entry settles when its thread has run, is at rest, and the
  issue carries neither `needs-triage` nor `needs-info`: a grill waiting on the
  owner has `needs-info` and stays `at-rest`.
- `reconcile` reads the thread of a triage entry settled in the last 7 days once
  more each run; an older one is not read. A run count above the settled one,
  or a running thread, reopens it (`woke`). The watcher does not see a settled
  entry, so a `woke` shows at the next reconcile.

## Settling a task entry

- A `--kind task` entry has no ticket. It is `running` while its thread runs and
  `settled` once the thread has run (a run count of 1 or more) and is at rest
  with no permission request, whatever any issue or PR says: a task whose
  branch's PR merged stays open while its thread runs.

## Unqueued issues

- `reconcile --ledger <file> --fleet <file>` lists an open issue in an active
  repo that was created since the earliest open entry launched, and that no
  entry of any stage, waiting row or `super-agent-claim` comment holds. Each
  is listed once (the ledger keeps `unqueued_offered`) and launched only on the
  owner's go.

## Stalls

- A stall (a completed run with no merged PR and no merge-gate summary, or a
  window passed with no new run) adds 1.
- A real step (a run ending in the merge-gate summary, or a PR opened) takes 1
  off, never below 0.
- An entry at 3 stalls gains none.
- `stalled` holds one `{key, thread, stalls, reason}` per stall counted now.
