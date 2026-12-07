# Handover

`scripts/` is under this skill's base directory; the ledger and fleet file are
defined in SKILL.md's `## The scripts` and `## Setup`.

A **handover** moves the super agent to a fresh thread so it runs the current
skill copy. It runs at the morning report on a day `scripts/handover.sh --due`
answers `due` true (the loaded copy is older than the source's), and never
otherwise: compaction, not the handover, holds the context down (the compact
guard compacts the thread at 150k), so a day on a current copy hands nothing
over, and the owner's pin request comes once per release. It is the one
exception to SKILL.md's The loop watcher rule and to the Hard rules: the
successor is launched without a claim and is never recorded or watched, and
this thread settles itself. The old thread, in this order:

1. Save every `projects` row of `t3_project_list` to a file as one JSON
   array (call again with `cursor` set to `nextCursor` until it is null). Then
   run `scripts/handover.sh --ledger <ledger> --from
   $T3CODE_THREAD_ID --out <bearings file> --projects <file>`, `<bearings
   file>` being `bearings.md` beside the ledger. It refreshes the global
   super-agent copy when the loaded one is stale, rewrites the super agent
   folder's generated settings ([setup](setup.md#the-guard-hook)), and writes
   the bearings file from the ledger, each `home.needs` line under Needs
   you. First it counts the scorecard rows still missing (the morning
   report wake has usually counted them already, and no day is counted
   twice); a failed row is printed, never a hold. The weekly review is the
   morning report's own step, not the handover's (`scorecard/README.md`). Exit 1
   (the refresh failed) still hands over; say so in chat.
2. Stop the watcher, so two super agents never run on one ledger: TaskStop
   its background shell when its id is in hand, else `kill` the pid held in
   `<ledger>.watch`, the watcher's lock, once `ps -o args= -p <pid>` shows
   it is a `watch.sh`. No lock file means no watcher runs, and a lock whose
   pid is gone or reused is taken over by the successor's start.
3. `list_scheduled_tasks`, note the morning report's time, and
   `delete_scheduled_task` each schedule bound to this thread (the morning
   report and the backstop); retro-runs are bound to repo projects and stay.
4. Launch the successor with `t3_thread_launch` in the super agent folder's
   project: `projectId` the answer's `home.project_id`, or this thread's
   project while that is null (the bearings' Needs you list already asks the
   owner to create the folder's project). No worktree, on this thread's
   provider instance and model (`t3 thread show $T3CODE_THREAD_ID --json`),
   its message two lines: `/super-agent`, then
   `Handover: read <bearings file>. Morning report at <HH:MM>.` If the launch
   fails, recreate the deleted schedules (the backstop only while
   `schedules.sh --fleet <fleet> --ledger <ledger>` answers it `enabled`),
   run the wake command (SKILL.md step 4) and post the `status.sh --ledger
   <file> --digest` block in place of its text, then say in one chat line that
   the handover failed: the next morning retries.
5. Settle this thread: `t3_thread_organize` action `settle` on it.
6. Post one line in chat: `Pin the new super agent: <link>`, the successor's
   `link`. No T3 tool pins a thread.

**When your first message carries a `Handover:` line, you are the
successor.** Record your own thread id first, `scripts/ledger.sh --ledger
<ledger> self`, replacing your predecessor's. Read the bearings file it names,
run After a restart or compaction, then recreate the schedules bound to this
thread with no question asked (the owner's yes to the morning report covers
them): the morning report from `scripts/schedules.sh --fleet <fleet> --morning
<HH:MM>`, `<HH:MM>` from the `Handover:` line, and the backstop as SKILL.md's
The loop step 3 says. Then post the `status.sh --ledger <file> --digest` block
in place of the wake command's text.

## A stale copy

Every wake command and reconcile answer carries `skill` {loaded, source, stale}:
`stale` true means this running copy is older than the one on `Gharib89/skills`.
Say so once in chat, naming both versions (no ledger need: no entry is stale):
the next handover above refreshes it, at the first morning report that
finds it stale. With no morning report scheduled, the refresh, `npx
skills@1.8.1 add Gharib89/skills --skill super-agent --agent claude-code -g
-y`, is the owner's to run or approve.
