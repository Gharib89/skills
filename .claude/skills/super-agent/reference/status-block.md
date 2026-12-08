# The status block

## Contents

- [Every wake](#every-wake)
- [A reviewer usage limit](#a-reviewer-usage-limit)
- [A need](#a-need)
- [An acknowledge mark](#an-acknowledge-mark)
- [A ruling](#a-ruling)
- [The digest](#the-digest)
- [Away and off hours](#away-and-off-hours)

`scripts/` is under this skill's base directory. Reconcile and the wake command
print the block for you, as `status` in their answer (`status.sh --help` lists
its fields); never compose it or rewrite it. Pass them `--instance <id>` with
this thread's provider instance, read once per session from `t3 thread show
$T3CODE_THREAD_ID --json` (`.thread.providerInstanceId`); without it the block
has no `Super agent on` line. The block opens with the **needs-you message**,
every open [need](#a-need) printed in full, then after a blank line the rows
`Merged`, `Finished`, `Running`, `Yours`, `Waiting` and `Reviewer limit`, one
line each; `Finished` lists each task settled on its `Result:` line as
`task:<slug>: <result>`, its link pointing at what the task produced; each
ticket is a link, and a `Running` ticket names the provider instance it launched
on and ends `(you spoke last)` when the owner's message is the newest from
outside its thread. `Yours` lists the entries the owner took ("I'll take"), each
with its pull request's state and how long it has been the owner's. A `task`
entry (a thread that is no ticket's) reads `task:<slug> (task)`, and an adopted
entry of either kind adds `(adopted)`. A posted block ends with one `Quota
<instance>` line per provider instance, its weekly and 5 hour remaining or
`unknown`, then a `Super agent on <instance>` line: the instance this thread
runs on.

## Every wake

The wake command (and reconcile) take `--fleet <fleet> --quota <file> --instance
<id>` (the fleet file's `work_week` sets the reminder clock), `<file>` the
latest saved quota read (Routing: `quota.sh --fleet <fleet> --save <file> --wake
<wake-id>`) and `<id>` this thread's provider instance. `launch.sh record`
answers a `status` of its own, from its baseline reconcile: post it the same
way. Every `status` answer:

- `block` holds the needs-you message when the needs changed or one is raised,
  then only the rows that changed since the last posted block, a row that
  emptied reading `<row>: none` (needs that emptied, `Nothing needs you now.`),
  and `Merged` and `Finished` list only what ended since that block.
  Reconcile and the wake command print it as their text section, or the
  **no-change line** (`no_change`) when it is empty: post that text as
  SKILL.md's step 4 says. A merge, a launch, a change to the waiting list and
  every need reach the owner this way.
- `away`, present only on a run without `--digest` while away or in off hours,
  is the [away line](#away-and-off-hours) to post in place of the block, which
  is then empty.
- `raised` lists the needs this block alerts: a need not alerted before, and a
  blocking need's one reminder. Nothing to do with it; the block carries them.
  A need you record after this wake's wake command is in no block yet: run
  `status.sh --ledger <ledger> --fleet <fleet> --quota <file> --instance <id>`
  and post its `block` at once, in place of the wake command's text: that text
  was printed before the need, so its no-change line would tell the owner
  nothing moved on the wake that asks them something.
- The owner answers in chat, `88 1` (ticket and option) or a bare `1` while one
  need with options is open: `ledger.sh --ledger <ledger> answer '<reply>'`
  names the need and the option, or exits 1 when the reply names none or
  several. Never open a question dialog: it blocks the loop until answered.
- A `status` holding only `error` built no block: act on the rest of the
  answer as usual, and tell the owner that error in chat.

## A reviewer usage limit

A hosted reviewer that answers a review request with a usage-limit notice is a
fact to record, not a hold: the run still sends its one request (the notice
carries no reset time, so the request is the only probe), and merges on the
fallback reviewer alone. When a run's merge summary, or a PR thread you read,
shows the notice, run `ledger.sh --ledger <ledger> limit <owner/name> --reviewer
<name>`; the first notice's time stays, and `Reviewer limit` then says that
repo's batch is merging on the fallback reviewer only. Clear it with `ledger.sh
--ledger <ledger> unlimit <owner/name>` when a later run records that reviewer
as landed, or the owner says it is back.

## A need

Record one when you escalate:

```sh
ledger.sh --ledger <ledger> need <key> --action <question> --reason <word> \
  --why <clause> --option <option> --option <option>...
```

The question reads `<verb> <ticket> <detail>`, and an option
`<label>: <consequence>` or a bare `<label>`.

`<key>` is the entry (or the waiting ticket); the action is the question without
its `?`, its second word the ticket (`name#n`, `owner/name#n` or `task:slug`),
the verb and ticket within its first 30 characters and the whole within 72.
`<word>` is the `escalate` row's `reason`, or for a need no row raised a word
naming its cause (`verify`, `merge-gate`, `cleanup`). Give 2 to 4 options, the
recommended one first, each label at most 5 words, the label ending at the first
`: `; a held call the owner answers in its own thread takes
`--answer-in <thread link>` and no options, your recommendation in `--why`.
`ledger need` refuses a need the message could not print, and a reason word it
does not know: its refusal lists the words.

The reason word sets the need's class. A **blocking need** is one whose thread
or the queue is stopped until the owner acts (`permission-hold`, `merge-gate`,
`scope`, `stall-cap`, `fault`, `no-instance`, `no-owner-skill`, `no-project`,
`stale-ship`, `route-ask`, `owner-steered`, `triage`, `launch`); it prints bold,
before the offers. An **offer** is one nothing waits on (`daily-offer`,
`unqueued`, `parents-done`, `stale-skill`, `pr-closed`, `issue-closed`,
`ask-first`, `owner-run`, `verify`, `cleanup`, `scorecard`); it prints behind
`Offer:`. Each need prints at most 6 lines, its options numbered from 1.

The block that first prints a need sets its alert mark. A blocking need still
open 4 working hours later (hours on the fleet file's `work_week` days) is
raised once more, and never again. Repeating `need` with the same action keeps
its time and both marks, whatever its reason word, so a re-escalation is never
raised twice. Each alert and reminder is logged in `needs-alerts.jsonl` beside
the ledger, which the scorecard counts. A need 0.46.0 recorded and pushed
counts as alerted at its `since`; it prints as its ticket's link and its action,
so record it again with `--why` and options: on the same key it keeps its marks,
whatever the new action.

Clear it with `ledger.sh --ledger <ledger> unneed <key>` once the owner has
answered, its ticket settles, or its stall resets, since nothing else clears
one. A `closed` ticket's need stays until the owner answers.

## An acknowledge mark

An `escalate` row that needs nothing of the owner yet (a stall you are already
handling, a fault you will retry) takes an **acknowledge mark**, not a need:
`ledger.sh --ledger <ledger> ack <key> --reason <the row's reason>`. It hides
that row and adds nothing to the block. It lapses once the entry's stage
changes, so the row prints again if the cause comes back.

## A ruling

Record the owner's answer with `scripts/ledger.sh --ledger <ledger> ruling
<text> --allow <call>`, which dates it. Pass `--allow` only when the answer lets
that call run unheld; when a thread later holds on it, the
[step-in](step-ins.md#the-step-ins) relaying the owner's answer cites it (a
deny is a ruling with no `--allow`). No ruling rides on a launch message: one
that changes how ship runs belongs in the repo's ship profile. A ruling of your
own on a merge-gate hold (`merge_gate_ruler: super-agent`) is recorded the same
way, then reported in the next block. A gate-hold ruling that holds for one
repo's later holds too adds `--repo <owner/name>`, and `ledger.sh --ledger
<ledger> scoped` lists it with its `repo` for the
[gate-hold step-in](step-ins.md#the-step-ins).

A ruling lapses 7 days after its date: `list`, `allowed` and `scoped` leave it
out from then on. When the owner says one should last, pin it with
`ledger.sh --ledger <ledger> pin <date> <text>`, its date and exact text as
`list` shows them. A preference a script reads lives where the script reads it:
a per-repo cap, a reviewer order or the work week in the fleet file or the
repo's ship profile, and a gate-hold ruling that holds for good in the fleet
file's standing waivers.

### The one-time rulings migration

Run this once, while the ledger has no `rulings_migrated` field
(`jq .rulings_migrated <ledger>` prints `null`) and holds a ruling written
before expiries (`jq '[.rulings[] | select(.expires == null)] | length'
<ledger>` prints more than 0); the migration sets that field, and from then on
skip this section.

1. Read every ruling, lapsed or not:
   `SA_NOW=<epoch of the oldest ruling's date at 00:00 UTC> ledger.sh --ledger
   <ledger> list`. Draft one row per ruling as `{date, text, mark, to}`:
   `mark` is `pin`, `lapse` or `move`, and a move's `to` names its
   destination.
2. Propose a mark for each: a preference a script reads moves to its fleet key
   or ship profile line, a `--repo` gate-hold ruling that holds for good moves
   to the fleet file's standing waivers, and any other ruling is pinned when it
   still holds and lapses otherwise.
3. Put the list on a page for the owner (an artifact, the rows grouped by mark
   with your reason for each), and post its link in chat. Wait for the
   owner to approve it or edit it; a row they strike is left unmarked, which
   lapses, unless its ruling already has its own `expires`, which it keeps.
4. Write each `move` into its destination first (the fleet key as
   [setup.md](setup.md) edits the fleet file, a profile line through that
   repo's own PR), then save the approved rows as a JSON array and run
   `ledger.sh --ledger <ledger> migrate-rulings <list.json>`. It refuses two
   things: a row whose date and text match no ruling (fix the row from `list`
   and rerun) and any run after the first. Post the owner its `pinned`,
   `lapsed` and `moved` lists in chat: the status block does not carry them.

## The digest

`status.sh --ledger <ledger> --digest` prints every row whatever changed, and
counts every `Merged` ticket and `Finished` task as listed, as any posted block
does, so the next block leaves them out.
Run it on the owner's "status", at the morning report and on the wake where
`ledger.sh list` shows `waiting` empty after the last block's `Waiting` row.
Give detail about one ticket only when the owner asks about it.

The first digest after an away or an off-hours stretch ends is the **return
digest**: a bold `Back after <duration>: ...` headline, every open need in
full, blocking needs first, a `Since <time>` section of what merged, launched
and failed, then the rest of the digest with no `Needs you` row. The morning
report is that text, so no second one is posted. A morning report already
scheduled keeps its time: re-run `scripts/schedules.sh --fleet <fleet>` to move
it to the start of work hours. A digest at a morning time inside off hours
alerts no need.

## Away and off hours

The **posture file** (`posture.json` beside the ledger) is written only by
`scripts/posture.sh` and read by the scripts that judge posture: status, watch,
the wake timer's tick, setup and the scorecard. Run `posture.sh` only on the
owner's own `away`, `away until HH:MM` or `back`; for other words about
leaving, ask. Read the posture with `posture.sh --ledger <ledger> --fleet
<fleet> show`. Convert the owner's time to 24-hour local `HH:MM`, and a
duration to the clock time it ends.

- `away` or `away until 17:00`: `posture.sh --ledger <ledger> --fleet <fleet>
  away [until 17:00]`. Away means "reach me on the phone for a blocking need";
  with no time it ends at the next start of work hours. A message from the owner
  while away gets its answer and does not end away.
- `back`: `posture.sh --ledger <ledger> --fleet <fleet> back`, then post
  `status.sh --ledger <ledger> --digest`'s block as printed: the [return
  digest](#the-digest).
  Typed in off hours, it lasts until work hours next end.

`posture.sh` exit 1 means the posture is set but publishing did not switch: tell
the owner, quoting `publish.status`; the next tick retries. A linked machine
publishes on its own switch, so the same call also sets it over that machine's
`ssh` string (`remote`, one entry per machine acted on); a machine that does not
answer keeps its last state, the next tick retries it, and it is no need and no
exit 1. A `need_threads.error` in its answer means no need thread started for
the open needs and nothing retries: tell the owner, quoting it, and run `away`
again once it is fixed.

**Off hours** is the clock: a day outside the fleet file's `work_week` or a time
outside its `work_hours`. It means "do not reach me": a blocking need raised
then is alerted at the next start of work hours. `away` typed in off hours opts
that stretch into phone alerts. A fleet file written before `work_hours`
existed has none and is judged at `09:00-18:00`: re-run setup to set the
owner's own hours.

While away or in off hours the watcher holds every change that is not urgent
([watch](watching.md#watch)). Each wake's text is then the **away line**, `Away
since 13:50: 2 need you, 4 merged, 2 launched` (or `Off hours since 18:00:
...`): post it as printed, never the block.

### Need threads

A phone notification shows a thread's title and `Input`, `Approval` or `Done`,
never the message, so while away a blocking need reaches the phone as its own
**need thread**, started by a script and never by you:
`scripts/need-thread.sh` (its header has the rules). `status.sh` starts one as
it alerts a blocking need while away, and `posture.sh away` starts one for each
blocking need already open. None starts while present, in off hours, for an
offer, for a need answered in its own thread (`--answer-in`), or while the
need's own thread already has a pending request. The thread runs the fleet
file's `need_thread.command` ([setup](setup.md)), titled with the action as a
question, and asks the owner with the need's reason as the question's header
chip and its options in order. A start that raises no question within
`need_thread.wait` seconds, or fails, is replaced by a notify-only thread with
the same title; when both fail, each poll tries again. The 4-hour reminder
starts a fresh thread titled with the ticket first
(`skills#1362 still needs you: merge with 1 review finding open?`)
and closes the first. The watcher reads each need thread's last line, `Answer:
<n>` or `Answer: other`, and a reply in range comes back as a `need-answered`
row; the first answer wins, even one in a thread the reminder, the fallback or
`back` closed, and a later one is dropped with one line. An answer
in the pinned thread (`ledger.sh answer`), `back` or `unneed` closes the
thread, and a
`need-thread-cleanup` row prints until it is settled
([wake actions](wake-actions.md#escalate)).

The wake timer runs `posture.sh tick`, which switches T3 Connect publishing off
at the start of off hours and on at the start of work hours (and `away` typed
in off hours switches it on), then reads `t3 connect status` back, on this
machine and on each linked one over SSH. A tick that fails is retried at the
next one.
