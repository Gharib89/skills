#!/usr/bin/env bash
# The scorecard: one row per day counted by `jq` from the ledger and its
# archive, the guard, timer, recurring-check and linked-machine logs, the second-view trial table
# `second-views.jsonl` and the pinned thread's transcript, so a
# new super-agent version is judged by counts and not by a model. `row` appends
# a day's row to `scorecard.jsonl` beside the ledger, replacing that day's row
# if one is there; `review` reads the rows of a week, or of a window of work
# days, against the targets.
#
#   scorecard row --ledger <file> [--day <YYYY-MM-DD>] [--thread <id>] [--transcript <file>]... [--version <v>]...
#   scorecard review --ledger <file> [--once | --week <YYYY-MM-DD> | --from <YYYY-MM-DD> --work-days <n> [--fleet <file>]] [--targets <file>]
#
# A day is a UTC day. `--day` counts that one day, replacing its row. With no
# `--day`, `row` backfills: it counts every day from the day after the latest
# row through yesterday (yesterday alone with no row yet), never replacing a
# row, and skips a day no transcript entry falls on. The super agent's morning
# report wake runs it on every fire, whether or not a handover follows, and a
# handover runs it again. The transcript is every
# Claude Code transcript (`*.jsonl` under `$CLAUDE_CONFIG_DIR/projects` and
# `~/.claude*/projects`, subagents aside) that names the thread id and loaded
# the super-agent skill: a child's transcript names the id too, in its launch
# message, but never loads this skill. The predecessor that launched the thread
# names it too and counts, so a row is the super agent's whole UTC day, the
# morning before its handover included. The thread id is `--thread`, else the
# ledger's `own_thread`, else `T3CODE_THREAD_ID`; `--transcript` reads the
# files given instead. The row is stamped with `--version`, else the version of
# the copy running this script.
#
# `review` covers the full week (Monday to Sunday, UTC) starting `--week`, by
# default the last full week, or with `--from` and `--work-days` the first <n>
# work days on or after `--from`, a work day being one whose weekday is in the
# fleet file's `work_week` (`--fleet`, default the super agent's own; Monday to
# Friday when the field is absent), against `../scorecard/targets.json`. What each
# number counts, the guard and timer logs' contract (a log not written yet is
# absent, never an error) and when a review raises a row are defined once, in
# `../scorecard/README.md`.
#
# stdout: `row --day` {row, file}: the row and the file it went to · `row` with
#         no --day {counted, skipped: [{day, why}], file}: the days counted and
#         the days skipped (`no transcript`) · `review` {week:
#         {from, to}, days, call_guard: {refused, merge_refused}, ask_first: {untold},
#         denied: {calls}, quota: {imbalanced}, codex_reviews: {read_share, landed,
#         weekly_unused, refused_after_pass}, needs: [text]}: the rows read, the week's
#         call guard refusals (merges among them), ask-first calls with no ruling or cleared
#         need before them, calls naming what the context floor cut took out, whether one
#         instance hit its quota floor while another left a weekly window unspent (1 or 0,
#         null with no `quota.jsonl`), the Codex review numbers (the share of the week's PRs
#         requested, by size; the share of the week's merged PRs Codex landed a round on,
#         by size, read from the host and null when no repo is named or a read fails; the
#         codex weekly quota left unused, per window ended; the usage-limit notices that
#         followed a passed request; each of the other three from the logs beside the
#         ledger, null with no log), one line per row to raise; `week`
#         is the first and last work day read for a window of work days ·
#         `review --once` (`scorecard.d/once.sh`) the review of the last full
#         week, or null when its mark holds that week
# exit: 0 answered · 2 usage, a need --once could not record or a mark it could
#       not write, an unreadable ledger, fleet or posture file, no thread id, no transcript
#       for it, an unread version, a malformed transcript, log, trial table, quota or review-check history, targets or
#       pattern file, a week or work day missing its row, or a file that could not
#       be read or written
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$(dirname "${BASH_SOURCE[0]}")/lib/context.sh" || sa_tooling "cannot source lib/context.sh"

usage='usage: scorecard row --ledger <file> [--day <YYYY-MM-DD>] [--thread <id>] [--transcript <file>]... [--version <v>]... | scorecard review --ledger <file> [--once | --week <YYYY-MM-DD> | --from <YYYY-MM-DD> --work-days <n> [--fleet <file>]] [--targets <file>]'
sa_help "$usage" "$@"
data="$(dirname "${BASH_SOURCE[0]}")/../scorecard"
cmd=${1:-}; shift || true
ledger='' day='' thread='' week='' once='' from='' work_days='' fleet=$sa_default_fleet targets="$data/targets.json" files=() versions=()
while [ $# -gt 0 ]; do
  case $1 in
    --once) once=true; shift; continue ;;
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2 ;;
    --day) sa_flag_value "$usage" "${2:-}"; day=$2 ;;
    --week) sa_flag_value "$usage" "${2:-}"; week=$2 ;;
    --from) sa_flag_value "$usage" "${2:-}"; from=$2 ;;
    --work-days) sa_flag_value "$usage" "${2:-}"; case $2 in [1-9]|[1-9][0-9]) work_days=$2 ;; *) sa_tooling "$usage" ;; esac ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2 ;;
    --thread) sa_flag_value "$usage" "${2:-}"; thread=$2 ;;
    --transcript) sa_flag_value "$usage" "${2:-}"; files+=("$2") ;;
    --version) sa_flag_value "$usage" "${2:-}"; versions+=("$2") ;;
    --targets) sa_flag_value "$usage" "${2:-}"; targets=$2 ;;
    *) sa_tooling "$usage" ;;
  esac
  shift 2
done
case $cmd in row|review) ;; *) sa_tooling "$usage" ;; esac
[ -n "$ledger" ] || sa_tooling "$usage"
# A window of work days takes both flags, and never a week too.
[ -z "$from$work_days" ] || { [ -n "$from" ] && [ -n "$work_days" ] && [ -z "$week" ]; } || sa_tooling "$usage"
for d in "$day" "$week" "$from"; do
  [ -z "$d" ] || [ "$(jq -rn --arg d "$d" 'try ($d | strptime("%Y-%m-%d") | mktime | strftime("%Y-%m-%d")) catch ""')" = "$d" ] \
    || sa_tooling "$d: not a calendar day, YYYY-MM-DD"
done
sa_read "$ledger"
dir=$(dirname "$ledger") card="$(dirname "$ledger")/scorecard.jsonl"
now=$(sa_now_s)

source "$(dirname "${BASH_SOURCE[0]}")/scorecard.d/days.sh" || sa_tooling "cannot source scorecard.d/days.sh"
[ -z "$once" ] || { source "$(dirname "${BASH_SOURCE[0]}")/scorecard.d/once.sh" || sa_tooling "cannot source scorecard.d/once.sh"; }

if [ "$cmd" = review ]; then
  source "$(dirname "${BASH_SOURCE[0]}")/scorecard.d/review.sh" || sa_tooling "cannot source scorecard.d/review.sh"
fi

# --- row ---------------------------------------------------------------------
card_days
if [ ${#versions[@]} -eq 0 ]; then
  v=$(jq -Rsr "$sa_jq_ver"'skill_version' "$(dirname "${BASH_SOURCE[0]}")/../SKILL.md" 2>/dev/null)
  [ -n "$v" ] || sa_tooling "the running copy's version is unread: pass --version"
  versions=("$v")
fi
if [ ${#files[@]} -eq 0 ]; then
  [ -n "$thread" ] || thread=$(jq -r '.own_thread // empty' <<<"$doc")
  [ -n "$thread" ] || thread=${T3CODE_THREAD_ID:-}
  [ -n "$thread" ] || sa_tooling "no thread id: pass --thread, or run in the super agent's thread"
  while IFS= read -r f; do
    case $f in */subagents/*) continue ;; esac
    sa_loaded_skill "$f" && files+=("$f")
  done < <(sa_transcript_roots | while IFS= read -r root; do grep -rlF --include='*.jsonl' -- "$thread" "$root" 2>/dev/null; done | sort -u)
  [ ${#files[@]} -gt 0 ] || sa_tooling "no transcript for thread $thread: none under ~/.claude*/projects loaded the super-agent skill"
fi
for f in ${files[@]+"${files[@]}"}; do [ -r "$f" ] || sa_tooling "$f: cannot read"; done
patterns=$(jq -Rsr 'split("\n") | map(select(length > 0 and (startswith("#") | not))) | join("|")' "$data/nothing-changed.txt") \
  || sa_tooling "$data/nothing-changed.txt: cannot read"
[ -n "$patterns" ] && jq -n --arg p "$patterns" '"" | test($p)' >/dev/null 2>&1 \
  || sa_tooling "$data/nothing-changed.txt: no pattern, or one that is no regex"
[ ! -f "$ledger.archive.jsonl" ] || jq -s . "$ledger.archive.jsonl" >/dev/null 2>&1 || sa_tooling "$ledger.archive.jsonl: not JSON lines"
[ ! -f "$dir/second-views.jsonl" ] || jq -s . "$dir/second-views.jsonl" >/dev/null 2>&1 || sa_tooling "$dir/second-views.jsonl: not JSON lines"

source "$(dirname "${BASH_SOURCE[0]}")/scorecard.d/logs.sh" || sa_tooling "cannot source scorecard.d/logs.sh"
source "$(dirname "${BASH_SOURCE[0]}")/scorecard.d/floor.sh" || sa_tooling "cannot source scorecard.d/floor.sh"
source "$(dirname "${BASH_SOURCE[0]}")/scorecard.d/wakes.sh" || sa_tooling "cannot source scorecard.d/wakes.sh"

source "$(dirname "${BASH_SOURCE[0]}")/scorecard.d/slim.sh" || sa_tooling "cannot source scorecard.d/slim.sh"
source "$(dirname "${BASH_SOURCE[0]}")/scorecard.d/quiet.sh" || sa_tooling "cannot source scorecard.d/quiet.sh"

rows='' counted=() skipped=()
for day in "${days[@]}"; do
# A backfilled day no transcript entry falls on is skipped, never an empty row.
if [ -z "$days_given" ] && [ -z "$(jq -r --arg d "$day" 'first(.[] | select(.ts // "" | startswith($d))) | 1' <<<"$slim")" ]; then
  skipped+=("$day"); continue
fi
row=$(jq -c --arg day "$day" --argjson v "$(json_list "${versions[@]}")" \
  --arg thread "${thread:-}" --arg nc "$patterns" --arg ncl "$sa_no_change_re" --argjson logs "$logs" --argjson timer "$timer" --argjson rlog "$rlog" --argjson clog "$clog" --argjson qlog "$qlog" --argjson cglog "$cglog" --argjson nlog "$nlog" --argjson cut "$cut" --argjson limit "$sa_context_limit" \
  --slurpfile led <(printf '%s\n' "$doc") --slurpfile archive <(cat "$ledger.archive.jsonl" 2>/dev/null) --slurpfile sv <(cat "$dir/second-views.jsonl" 2>/dev/null) "$sa_jq_norm$sa_jq_open$sa_jq_changing$sa_jq_floor$sa_jq_wakes"'
  def wsum: reduce .[] as $t ({in: 0, cw: 0, cr: 0, out: 0}; .in += $t.in | .cw += $t.cw | .cr += $t.cr | .out += $t.out);
  def total: .in + .cw + .cr + .out;
  def weighted: .in + 2 * .cw + 0.1 * .cr + 5 * .out;
  def median: sort | length as $n | if $n == 0 then null elif $n % 2 == 1 then .[($n - 1) / 2]
    else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
  def per($n): if $n > 0 then (. / $n * 100 | round) / 100 else null end;
  def bycause: group_by(.cause) | map({key: .[0].cause, value: length}) | from_entries;
  # Every script or tool that changes state (`lib/changing.sh` holds the ledger and
  # host patterns): one this list misses counts as changing nothing.
  def changing_bash: [ledger_write(ledger_verbs), "owner-read\\.sh"] + acting_scripts + host_writes
    + ["chezmoi\\s+apply", "npx\\s+skills"] | join("|");
  def changing_tools: ["mcp__t3-code__t3_thread_launch", "mcp__t3-code__t3_thread_send", "mcp__t3-code__t3_thread_organize",
    "AskUserQuestion", "PushNotification", "mcp__t3-code__t3_thread_interrupt", "mcp__t3-code__t3_thread_configure",
    "mcp__t3-code__schedule_task", "mcp__t3-code__delete_scheduled_task", "mcp__t3-code__delegate_task",
    "mcp__t3-code__link_pull_request", "Write", "Edit", "Agent", "Artifact"];
  # The wakes of one transcript: a wake is a turn start (a user entry that is no
  # tool result and no boilerplate) and runs to the next. Tokens are summed once
  # per API call: a message id seen again replaces its earlier usage. The answer
  # of a wake command (`wk`) marks its wake changed when it acted, and `judge`
  # when it left a verify or escalate row.
  def wakes: reduce .[] as $e ({w: [], bg: {}, seen: {}};
    if $e.u and $e.wk != null then
      (if (.w | length) == 0 then . else (.w | length - 1) as $cur
        | .w[$cur].changed = (.w[$cur].changed or $e.wk.acted) | .w[$cur].judge = (.w[$cur].judge or $e.wk.judge) end)
    elif $e.u then ($e.text // "" | sub("^\\s+"; "")) as $t
      | if $e.text == null or $e.skip or ($t | boiler) then .
      else .bg as $bg | .w += [{ts: $e.ts, cause: ($t | cause($bg; $e.origin)), text: $t,
        tok: {in: 0, cw: 0, cr: 0, out: 0}, api: 0, changed: false, judge: false, msgs: 0}] end
    elif (.w | length) == 0 then .
    else (.w | length - 1) as $cur | .seen[$e.id] as $prev | ($prev.w // $cur) as $own
      | (if $prev then .w[$own].tok |= with_entries(.value -= $prev.use[.key]) else .w[$cur].api += 1 end)
      | .w[$own].tok |= with_entries(.value += $e.use[.key])
      | .seen[$e.id] = {w: $own, use: $e.use}
      | .w[$cur].msgs += ([$e.texts[]? | select(length > 0)] | length)
      | reduce $e.tools[] as $t (.;
          (if $t.name == "Bash" and $t.bg then .bg[$t.id] = $t.cmd else . end)
          | if ($t.name == "Bash" and (($t.cmd // "") | test(changing_bash))) or ($t.name | IN(changing_tools[]))
            then .w[$cur].changed = true else . end)
    end) | .w;
  . as $all
  | [group_by(.f)[] | wakes[]] | map(select(.api > 0 and (.ts // "" | startswith($day)))) as $wakes
  | [$all[] | select(.u | not) | select(.ts // "" | startswith($day))] as $calls
  | [$calls[] | .texts[] | select(length > 0)] as $msgs
  | [$calls[] | .tools[] | select(.name == "Bash") | .cmd // ""] as $cmds
  | ($nlog // []) as $nl
  | def today($ev): [$nl | to_entries[] | select(.value.event == $ev and (.value.at // "" | startswith($day)))];
    def again($ev): [today($ev)[] | .key as $i | .value as $x
      | select(any($nl[:$i][]; .event == $ev and (.key | norm_repo) == ($x.key | norm_repo) and .action == $x.action))] | length;
  ($day | strptime("%Y-%m-%d") | mktime) as $d0 | ($d0 + 86400) as $d1
  | ([$led[0].entries[]] + $archive) as $ents
  | def ended: (.settled_at // (if is_open then null else .updated_at end));
    def epoch: if . == null then null else sub("[.][0-9]+"; "") | fromdateiso8601 end;
    ([$ents[] | select((.launched_at | epoch) as $a | $a != null and $a < $d1)
      | select((ended | epoch) as $e | $e == null or $e >= $d0)] | length) as $open
  | ([$ents[] | select((ended | epoch) as $e | $e != null and $e >= $d0 and $e < $d1)] | length) as $settled
  | ([$all | group_by(.f)[] | fresh_calls($day) | ctx] | median) as $fresh
  | ([$all | group_by(.f)[] | compacted_calls($day) | ctx] | median) as $compacted
  | ([$calls | unique_by(.id)[] | ctx] | if length == 0 then null else (([.[] | select(. > $limit)] | length) / length * 100 | round) / 100 end) as $over
  | (if $cut == null then null else {calls: [$calls[] | .tools[] | select(cut_call($cut))] | length} end) as $denied
  | ($wakes | map(.tok) | wsum) as $tok
  | ($wakes | map(select(.changed | not) | .tok) | wsum) as $nctok
  | ($wakes | map(select(.cause | IN("watcher", "backstop", "wake timer")))) as $routine
  | def guard: {blocks: map(select(.event == "block" and (.at // "" | startswith($day)))) | length,
      passes: map(select(.event == "pass" and (.at // "" | startswith($day)))) | length};
  {day: $day, versions: $v, thread: (if $thread == "" then null else $thread end),
   workload: {open: $open, settled: $settled},
   routing: ([$ents[] | select(.adopted != true) | select((.launched_at | epoch) as $a | $a != null and $a >= $d0 and $a < $d1)]
     | {launches: length, unrouted: map(select((.routed // "") | IN("route", "owner") | not)) | length}),
   second_view: ([$sv[] | select((.at // "" | epoch) as $a | $a != null and $a < $d1)] as $sl
     | [$sl[] | select(.event == "view" and .trial == true)] as $tv | ($tv | length) as $n
     | [$sl[] | select(.event == "taken" and (.view as $v | any($tv[]; .view == $v)))] as $tk
     | {views: $n, taken_per_view: (["shared", "only_A", "only_B", "disagree"] | map({key: ., value: (. as $s | if $n == 0 then null else (([$tk[] | select(.section == $s)] | length) / $n * 100 | round) / 100 end)}) | from_entries)}),
   messages: {count: ($msgs | length), per_open: ($msgs | length | per($open)),
     nothing_changed: ([$msgs[] | select(test($nc; "i"))] | length),
     no_change_lines: ([$msgs[] | select(test($ncl))] | length),
     over_1500: ([$msgs[] | select(length > 1500)] | length), median_chars: ($msgs | map(length) | median),
     after_no_action: ($wakes | map(select((.changed | not) and .msgs > 0)) | {count: length, by_cause: bycause})},
   needs: {recorded: ([$cmds[] | select(test("ledger\\.sh[^|;&\\n]*?\\sneed\\s"))] | length),
     alerted: (today("alert") | length), alerted_twice: (again("alert") + again("reminder"))},
   guards: (if $logs == {} then null else $logs | map_values(guard) end),
   call_guard: (if $cglog == null then null
     else {refused: ([$cglog[] | select(.event == "refused" and (.at // "" | startswith($day)))] | length),
       told: ([$cglog[] | select(.event == "told" and (.at // "" | startswith($day)))] | length),
       merge_refused: ([$cglog[] | select(.event == "refused" and .reason == "merge" and (.at // "" | startswith($day)))] | length)} end),
   timer: (if $timer == null then null
     else [$timer[] | select(.event == "closed" and (.at // "" | startswith($day))) | .minutes] as $m
       | {outages: ($m | length), median_minutes: ($m | median), worst_minutes: ($m | max)} end),
   remote: (if $rlog == null then null
     else [$rlog[] | select(.at // "" | startswith($day))] as $r
       | [$r[] | select(.event == "wake") | ((.at | fromdate) - (.rest_at | fromdate)) / 60 | . * 10 | round / 10] as $m
       | {wakes: ($m | length), median_minutes: ($m | median), worst_minutes: ($m | max),
          unreadable: ($r | map(select(.event == "unreadable")) | group_by(.reason) | map({key: .[0].reason, value: length}) | from_entries)} end),
   checks: (if $clog == null then null
     else [$clog[] | select(.at // "" | startswith($day))] as $c
       | {fires: ([$c[] | select(.event == "fire")] | length),
          missed: ([$c[] | select(.event == "missed") | "\(.key) \(.at)"] as $m
            | [$c[] | select(.event == "missed" or (.event == "fire" and .sent == false and ("\(.key) \(.at)" | IN($m[]) | not)))]
            | length)} end),
   questions: (if $qlog == null then null
     else [$qlog[] | select(.event == "changing")] as $ch
       | [$qlog[] | select(.event == "flag" and (.at // "" | startswith($day)))] as $fl
       | ($fl | map(. as $f | {prompt_id, at, calls: [$ch[] | select(.prompt_id == $f.prompt_id) | {tool, call}]})
           | map(select(.calls | length > 0))) as $turns
       | {asked: ($fl | length), with_write: ($turns | length), turns: $turns} end),
   ask_first: (if $qlog == null then null
     else [$qlog[] | select(.event == "ask-first" and (.at // "" | startswith($day)))] as $af
       | {calls: ($af | length), untold: ([$af[] | select(.before == null)] | length),
          untold_calls: [$af[] | select(.before == null) | {at, class, call}]} end),
   wakes: {count: ($wakes | length), per_open: ($wakes | length | per($open)),
     by_cause: ($wakes | bycause),
     changed_nothing: ($wakes | map(select(.changed | not)) | length),
     changed_nothing_by_cause: ($wakes | map(select(.changed | not)) | bycause),
     routine: ($routine | map(select(.changed | not)) as $nc | ($routine | map(.tok) | wsum | weighted) as $rw
       | {count: length, median_api: (map(select(.judge | not) | .api) | median),
          changed_nothing_share: (length | if . > 0 then (($nc | length) / . * 100 | round) / 100 else null end),
          changed_nothing_spend_share: (if $rw > 0 then (($nc | map(.tok) | wsum | weighted) / $rw * 100 | round) / 100 else null end)})},
   floor: {fresh: $fresh, compacted: $compacted, over_150k: $over},
   denied: $denied,
   tokens: {total: ($tok | total), weighted: ($tok | weighted | round), per_open: ($tok | weighted | per($open)),
     nothing_changed_share: (if ($tok | weighted) > 0 then (($nctok | weighted) / ($tok | weighted) * 100 | round) / 100 else null end)}}
  ' <<<"$slim") || sa_tooling "cannot count the row for $day"
card_quiet "$day"
rows+="$row"$'\n' counted+=("$day")
done

card_write
