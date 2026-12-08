# Scorecard

`scripts/scorecard.sh` counts one row a day from the ledger and its archive, the
guard, timer, recurring-check and linked-machine logs, and the super agent's
transcripts; its header gives the usage and output. `scorecard.jsonl`, beside
the ledger, holds the rows. `row` with no `--day` backfills: it counts each
day after the latest row through yesterday, and skips a day no transcript
entry falls on. The morning report wake runs it on every fire, whether or not a
handover follows, and a handover runs it again, which counts no day
twice; a `--day` run counts one day by hand, replacing its row. Each morning
report fire then runs the weekly review step, `review --once --ledger <file>`:
once a week it reviews the last full week and records each line of the review's
`needs` as a ledger need (`task:review-<week>-<n>`, reason `scorecard`), an
offer in the status Needs you block until cleared. The mark
`scorecard-reviewed`, beside the ledger, holds the Monday of the last week
reviewed and is written only after every line is a need, so a failed step runs
again on the next fire and every other fire that week answers null.

`review --from <day> --work-days <n>` reads a window instead of a week: the
first `<n>` work days on or after `<day>`, a work day being a UTC day whose
weekday is in the fleet file's `work_week` (Monday to Friday when absent). It
ignores non-work days, refuses a work day with no row by name, and judges the
targets and needs over the window's rows as for a week; a slice's before and
after windows are read this way.

## What a row counts

- **Transcripts**: every super-agent session that names the thread id, so
  the predecessor that launched the thread counts too: a day's row is all the
  super agent did that UTC day, the morning before a handover included. A
  child or subagent never loaded this skill and never counts.
- **Workload**: `open` is every entry (ledger and archive) launched before the
  day ended and not settled before it began; `settled` the entries settled that
  day. The per-open numbers divide by `open`.
- **Routing**: `routing.launches` counts the entries (ledger and archive) the
  super agent launched that UTC day, by `launched_at`, leaving out an adopted
  entry (`adopted: true`), a thread the owner started. `unrouted` counts those
  whose `routed` field is neither `route` nor `owner`: `launch` records
  `routed` on every launch, so a launch that skipped `route`, or an entry
  from before the field existed, reads as unrouted. Target 0 unrouted.
- **Second view**: `second_view.views` is the trial views in
  `second-views.jsonl` (beside the ledger) up to the end of the day, a trial
  view being a two-read view the trial counted. `taken_per_view` is, per
  section (`shared` (Both raised), `only_A`, `only_B`, `disagree` (They
  disagree)), the points the owner took from those views divided by `views`,
  to two decimals. All four are
  `null` with no trial view yet. No target: the trial's end is when the owner
  reads these numbers and decides.
- **Message**: one non-empty text block of an assistant entry, timestamped that
  day. `over_1500` counts those longer than 1,500 characters; `median_chars` is
  their median length, the two middle lengths averaged when the count is even
  (baseline 833 on 19 Nov, target 300). `no_change_lines` counts the messages
  that are exactly the no-change line (glossary), such as
  `No change: 1 needs you, 3 running`. `after_no_action` counts the wakes
  that changed nothing yet posted a message, in all and `by_cause` (baseline
  31 on 19 Nov; target 0 from the watcher).
- **Messages while the owner is not typing**: `messages.per_hour_not_typing`
  rates the messages in gaps of 60 minutes or more between the owner's own
  typed messages (a turn start that is no watcher, timer, backstop or other
  wake line), a gap running to the next one, or after the last one to the
  transcripts' last entry, cut to the day. `all` and `quiet` each give `hours`,
  `messages` and `per_hour` (`null` with no hours); `quiet` keeps the minutes
  in off hours (outside the fleet file's `work_week` and `work_hours`) or in
  the away window of `posture.json` (ended by a `back`; only the latest one is
  known), and `quiet_share` is its share of `all`'s messages. Baseline 5.7 an
  hour (45 messages in 474 minutes of the three longest gaps, measured from
  the pinned thread's 19 Nov transcript); `quiet.per_hour` targets 1 or less.
  The 60 minutes is a guess that holds those gaps (about 158 minutes each),
  not re-measured on that day.
- **Pushes**: `pushes` counts, from the T3 service log (`SA_T3_SERVICE_LOG`,
  default `~/.t3/userdata/logs/boot-service.log`), the pinned thread's
  turn-end pushes: `publishing agent activity for thread` entries with that
  thread id and a `completed` or `failed` phase, the third of a turn's pushes
  and the only one that notifies the phone (measured by a probe of how the
  phone is kept silent in off hours). `turn_end` is the day's count and
  `off_hours` those outside work hours, target 0, and `away` those inside the
  away window of `posture.json` (the pinned thread's own `Done` pushes while
  the owner is away; no target yet). The entries have a
  time and no date, so the date is counted back from the log's last write, a
  day for each time that runs backwards: a silent day in the log shifts the
  dates before it. `null` with no readable log or no thread id, never 0.
- **Nothing changed**: a message matching any pattern in
  [nothing-changed.txt](nothing-changed.txt), case-insensitive.
- **Wake**: a turn start, a user entry that is no tool result and no harness
  boilerplate (a skill load, a compaction summary, a slash command's echo),
  running to the next one. A wake that made no API call is not counted. Its
  cause comes from its text: `watcher`, `backstop`, `owner`, `compaction
  resume`, `other background`, `other scheduled`, `restart or harness`,
  "wake timer" (the line the wake timer sends), `recurring check` (a
  `Recurring check:` line) or `other`; a `Watcher:` line, sent by a watcher the
  wake command started, is `watcher`.
- **Routine wake**: a `watcher`, `backstop` or "wake timer" wake.
  `wakes.routine` counts them: `median_api`, the median API calls of those
  whose wake command left no verify or escalate row (target 3);
  `changed_nothing_share`, the share that changed nothing (target 0.1 or less);
  and `changed_nothing_spend_share`, their share of the routine wakes'
  weighted tokens (target 0.05 or less).
- **Changing call**: a tool call that writes state: a `ledger.sh` write, a
  launch, claim, merge, cleanup, owner-read, intake or handover script, a `gh`
  issue or PR write, a `git` commit, push, merge or worktree change, a T3
  thread send, launch or interrupt, a schedule change, `Write`, `Edit`,
  `AskUserQuestion` or `PushNotification` (the full lists are `changing_bash`
  and `changing_tools` in the script), and a wake command whose answer removed
  or launched anything or whose text is a status block, not the no-change
  line. A wake with none **changed nothing**;
  `wakes.changed_nothing_by_cause` counts those by cause (baseline 24 of 53
  watcher wakes on 19 Nov, target 0 from the watcher).
- **Tokens**: input, cache write, cache read and output, counted once per API
  message id. `weighted` is input + 2 x cache write + 0.1 x cache read + 5 x
  output; `nothing_changed_share` is the weighted share spent in wakes that
  changed nothing. `per_open`, weighted tokens per open entry, targets 316,380,
  40% below the first counted week.
- **Context floor**: `floor.fresh` is the median context (input, cache write
  and cache read) of the first call of each transcript whose first call fell
  that day; `floor.compacted` the median of the first call after each
  compaction summary. `null` with none that day. Baselines before the cut:
  65.0k fresh, 76.4k after a compaction; `floor.fresh` targets 32k and
  `floor.compacted` 42k.
  `floor.over_150k` is the share of the day's calls (one per API message)
  whose context is above 150k, `null` with no call; baseline 0.56, target 0.1
  or less, the point where the compact guard compacts the pinned thread.
- **Cut calls**: `denied.calls` counts the day's calls that name what the super
  agent folder's `.claude/settings.json` cut: a denied tool or a tool of a
  denied server, a `Skill` call for a switched-off skill, or a `ToolSearch`
  query naming one in full as one of its terms. `null` when the folder holds no
  such file. The review sums the week's count and raises one row when the sum is
  above 0; it has no target during the trial
  ([setup](../reference/setup.md#the-context-floor-cut)).
- **Needs**: `recorded` counts `ledger.sh need` calls in the transcript.
  `alerted` counts the day's `alert` lines in `needs-alerts.jsonl`, the log
  `status` writes beside the ledger as it raises a need, since `unneed` removes
  a need from the ledger. `alerted_twice` counts the day's alerts of a key and
  action already alerted before, plus each reminder past the one a blocking
  need gets: the target is none beyond that reminder. `away` counts the
  blocking needs raised while away (the day's alert and reminder lines of
  `needs-alerts.jsonl` marked `away: true`) and how many `reached` the phone as
  a need thread: one whose `asked` line in `need-threads.jsonl` (the log
  `need-thread.sh` writes beside the ledger) follows that alert and precedes the
  next of the same need, which is a titled `Input` on the phone. `unreached` is
  the rest, target 0 on every day. `service_log` cross-checks the reached
  threads against the T3 service log: how many appear in a `waiting_for_input`
  entry (`null` with no readable log, never 0). `answer_median_minutes` is the
  median from a need's alert to its answer in its need thread (`null` with
  none; no target yet).
- **Questions**: the day's flagged owner turns, from `question-flag.jsonl`
  (`asked`), and `with_write` those holding a changing call the observe hook
  logged against the prompt's id, `turns` listing each with its calls; `null`
  with no log. The review lists each such turn. Which calls change something is
  `lib/changing.sh` and `observe.sh`'s list
  ([owner question](../reference/owner-question.md)); a recorded need is not
  one.
- **Ask-first calls**: the day's `ask-first` lines the observe hook writes to
  `question-flag.jsonl`, one per call of the four classes on SKILL.md's
  ask-first list, in any turn (`calls`), and `untold` those with no ruling,
  cleared need or `standing` (a spec parent in `parents_offered`) before them
  (`before` null), `untold_calls` listing each. Target 0 untold; baseline 3,
  the untold calls counted in the week before the ask-first log existed. The
  review sums the week's `untold` and lists each untold call, since a hook
  cannot tell a call the owner gave in plain words from one nobody asked for:
  the owner reads each at the weekly review. A relaunch of a thread is not
  counted: the hook cannot tell it from the stall ladder's own rethread.

## Quota balance

The weekly review also reads `quota.jsonl`, beside the ledger: `quota` writes
one line to it for each fresh read taken with `--save` (a saved read reprinted
for the same wake adds none), the read as printed. `quota.imbalanced` is 1 when,
within the week (Monday to Sunday, UTC, by each read's `read_at`), one
instance hit its quota floor while another ended a weekly window with over 30%
left, else 0. It is `null` with no `quota.jsonl`, and a line that is not JSON
is refused by name. Only an instance with `status` `available`, a driver `quota`
reads (`claude`, `codex`, `agy`, `pi`) and a weekly bucket counts, on either
side. Its weekly bucket is `week` when it has one, else the weekly bucket with
the most left.

- **Hit its floor**: in one read, the weekly bucket's `remaining` is under the
  instance's `weekly_reserve` (0 in the hour before that bucket resets), or its
  5h bucket (the one with the least left) is under its `five_hour` floor, on any
  driver, as route and `review-check` judge it: the instance's own `floors`,
  else that read's, else `five_hour` 0.1 and `weekly_reserve` 0.05.
- **A window ended**: a window is the run of an instance's reads that share one
  weekly `resets_at`. It ends at the instance's last read before a read with
  another `resets_at`, or at its last read in the week when its `resets_at`
  falls inside the week. A read with no `resets_at` is no window. The window's
  `remaining` is that last read's.

Target 0, checked by the review itself, not from a row: when the week is
imbalanced the review raises one row naming the instance at its floor and the
one with the unspent window, since the owner reads whether routing should have
spent the second first.

## Codex reviews

`review-check` (a ship profile's `Quota-check:` for Codex) logs each decision as
one line of `review-checks.jsonl`, beside the ledger: {at, repo, pr, lines, size
(`large` or `small`, as `review-check` sizes it), instance, verdict (`request`,
`skip` or `unchecked`), step, reason}. The weekly review reads the
`codex_reviews` numbers from it, `quota.jsonl` and the ledger's `review_limits`;
`landed` alone reads the host. With no log yet each logged number is `null`; a
line that is not JSON exits 2 naming the file.

- **`read_share`**: `{large, small}`, the share (0 to 1) of the week's distinct
  `repo#pr` decisions whose verdict was `request`, by size, the last decision on
  a PR counting and `unchecked` ones left out; `null` for a size with no PR.
- **`landed`**: `{large, small}`, the share (0 to 1, rounded to 3 decimals) of
  the PRs merged in the week on which Codex landed a round, by the size
  `review-check` uses. A round landed when the PR holds a review by Codex's
  login (findings) or a comment by it whose first prose line is `Codex Review:
  Didn't find any major issues` (a clean round, which posts no review); its
  status and refusal comments are no round. The repos read are those the
  ledger's entries, its archive rows updated in or after the week, and the
  week's `review-checks.jsonl` lines name, one GitHub search per repo through
  `gh`, reading each PR's first 100 reviews and comments: a PR merged in the
  week with more and no round among them is a failed read, and so is a search
  matching more PRs than it returns (GitHub's search stops at 1,000). `null` for
  a size with no merged PR, and `null` whole when no repo is named or any repo's
  read fails, so a failed read never reads as 0; a failed read names its repo
  and reason on stderr. It differs from `read_share`: `read_share` counts the
  requests the check let through, per PR it checked, and `landed` counts the
  rounds that reached a merged PR, whether or not the check ran.
- **`weekly_unused`**: for each weekly window of a codex instance that ended in
  the week (the window rule of Quota balance above), `{instance, unused}`, the
  points of its weekly quota left, `remaining` times 100, rounded. Target
  under 30 (`max` 29): one row names the window with the most left.
- **`refused_after_pass`**: how many of the ledger's open `review_limits` rows
  for reviewer `codex`, whose `since` is in the week, follow a `request`
  decision in that repo in `review-checks.jsonl` made earlier that same week. A
  row `ledger unlimit` already cleared is not seen, so the count is a lower
  bound. Target 0: one row names
  the repos.

## Logs

The question flag and the observe hook write `question-flag.jsonl`, one line per
flagged prompt `{at, event: "flag", prompt_id}`, per changing call in its turn
`{at, event: "changing", prompt_id, tool, call}`, per ask-first call in any turn
`{at, event: "ask-first", prompt_id, class, tool, call, before}` (`class` one of
`fix`, `issue`, `thread`, `fleet`; `before` one of `ruling`, `cleared-need`,
`standing` or null), and per input they could not judge `{at, event: "unjudged",
why}`; a line that is not JSON is refused by name. Each guard writes
`<name>-guard.jsonl` beside the ledger, one JSON line per event, `{at, event:
"block" | "pass"}`, except the call guard. Its `call-guard.jsonl` holds one line
per event, each with `at`: `refused` (a send: `{reason, thread, tool}`; a direct
`ssh`, `scp` or `rsync` call: `{reason: "direct-ssh", command, tool}`; a merge:
`{reason: "merge", tool, command}`, no `command` for the T3 merge tool), `told`
(`{thread, tell_at}`, a send the owner's `tell` let through) and `unjudged`
(`{why}`, a send it could not judge, never counted). The row's `call_guard`
counts the day's `refused` and `told` lines and, among the refused,
`merge_refused`; the review's `call_guard.refused` and
`call_guard.merge_refused` sum the days' counts. They have no target, so they
raise no row (Targets, below). The wake timer writes `wake-timer.jsonl`, one
line per outage step, `{at, event: "opened" | "wake" | "notify" | "closed"}`;
the row's `timer` counts the day's `closed` lines and their `minutes`. A limit
stop the timer holds until its reset opens no outage and closes one already
open, so an outage counts only up to the hold. The recurring checks
(`checks.sh`, run on each timer tick) write `checks.jsonl`: `{at, event: "fire",
key, reasons, sent}`, `{at, event: "missed", key, minutes}` (its last run two
intervals old or more) and `{at, event: "ended", key, why}`. The row's
`checks` holds `fires`, the day's fire lines, and `missed`, its missed lines
plus its fire lines with `sent` false that name no missed run (target 0). The
watcher writes
`remote-watch.jsonl`, its linked-machine log: `{at, event: "rest", key, machine,
rest_at}` once per rest it reads over SSH, `{at, event: "wake", key, machine,
rest_at, reported}` when a wake reports that rest, and `{at, event:
"unreadable", machine, environment_id, reason}` per failed machine read (`ssh`
or `no-ssh`; a thread its machine does not know is no failed read of the
machine). The row's `remote` counts the day's `wake` lines and their minutes
from `rest_at` to `at` (`wakes`, `median_minutes`, `worst_minutes`), and
`unreadable`, the day's failed reads by reason. A log not written yet is `null`
in the row, never an error; a log with a line that is not JSON is refused by
name. A row for a thread with no transcript that loaded this skill is refused
too, rather than counted as an empty day.

## Targets

[targets.json](targets.json) maps a dotted path into the row to its `max`. A
target still tagged with the `slice` that owns it is inert: that slice drops
the tag when it lands, so the review never raises a row for work not shipped.
The weekly review refuses a week missing some day's row, naming the day to
count with `row --day`; a week with no row at all predates the scorecard and
raises nothing. Otherwise it raises one row per live target a day of the
week went over, and one per guard logged in each of the four weeks ending with
that week and blocking nothing in them. A number with no target raises none,
except `denied.calls`. `quota.imbalanced`, `codex_reviews.weekly_unused` and
`codex_reviews.refused_after_pass` are no row paths: the review counts them
itself (Quota balance and Codex reviews, above).

One number is read at the weekly review rather than counted: **non-ticket asks
done inline or mishandled**, baseline 7 (the week before tasks shipped),
target 0. At the review, read the week's owner asks that were no ticket's,
and count each one answered inline
with new reading, a test or a change, or launched without `launch.sh task`
([tasks](../reference/tasks.md)). `scorecard.sh` does not count it because
telling a non-ticket ask apart, and an answer from the record apart from new
work, is a judgment of the owner's words that no count over the transcript
makes soundly; so it has no row path and no line in `targets.json`.
