#!/usr/bin/env bash
# Print the super agent's status block from the ledger alone, and say whether it
# is worth posting. The block is the only report the owner reads: the super agent
# posts `block` as printed, never rewrites it, and posts nothing when `block` is
# empty.
#
#   status --ledger <file> [--quota <file>] [--instance <id>] [--fleet <file>] [--digest]
#
# The block opens with the needs-you message: the ledger's open needs printed in
# full, blocking needs first, each its question, its `Why:` line and its options
# from 1 (or where to answer it), set apart by blank lines (`needs_text` in
# lib/needs.sh). The rows follow after a blank line, in this order, an empty row
# left out: `Merged` (a ship entry whose PR merged and that no
# digest has listed yet), `Finished` (a task settled on its `Result:` line that no block
# has listed yet: `task:<slug>: <result>`, its link pointing at what the task
# produced), `Running` (an open entry, read as at its merge gate, in
# review, launched, running or at rest; a `task` entry reads `task:<slug> (task)`
# and an adopted one adds `(adopted)`; a steered entry, one whose newest message from
# outside its thread is the owner's, ends with `(you spoke last)`), `Yours` (an
# owner-run entry, `ledger take`, in any open stage, out of `Running`: its link, its pull
# request's state and how many days the owner has had it), `Waiting` (the waiting list, in its
# order), `Reviewer limit` (a repo whose hosted reviewer hit its usage limit: its
# batch is merging on the fallback reviewer only, until `ledger unlimit`). A
# Running ticket names the provider instance it launched on, where the ledger holds one.
# Each ticket is a Markdown link to its issue, a merged one's PR a second
# link. The ledger keeps the rows of the last block it printed (`status`), so a
# run knows whether any row changed since. A plain run (`reconcile` makes one on
# every wake) prints only the rows that changed, a row that emptied as
# `<row>: none` (needs that emptied as `Nothing needs you now.`), and a run with nothing
# changed prints none; `--digest` prints
# every row whatever changed (the owner's "status", the morning report, an
# emptied waiting list), and only a digest lists the recurring checks (`Checks`,
# after the rows: each check's key, interval, condition, end and command). Any printed block counts its Merged tickets as listed,
# so Merged holds only the merges since the last block, and its Finished tasks too
# (`status.finished_ack` keeps each as `<key> <settled_at>`, so a slug used again prints).
#
# A need is printed with its alert mark: the needs print whenever one has no
# `alerted` yet, and status sets it. A blocking need alerted 4 working hours ago
# (hours on the fleet file's `work_week` days in local time; --fleet defaults to
# `super-agent/fleet.json` under $XDG_CONFIG_HOME, Mon to Fri when absent) is raised once more: status sets its `reminded` and the needs print
# again; never a third time. A need 0.46.0 pushed counts as alerted at its
# `since`. Each alert and reminder is a line in `needs-alerts.jsonl` beside the
# ledger, {at, event: alert|reminder, key, action, class[, away: true]}, which the scorecard
# counts. While the owner is away, a blocking need so raised also starts its need thread
# (`need-thread.sh`), in this run, under the lock it holds.
#
# With --quota <file> (`quota`'s answer), a posted block ends with one `Quota <id>`
# line per provider instance: its weekly and 5 hour remaining as a percentage, or
# `unknown`. Those lines never make a block post: the figures move every wake, so
# only a changed row does.
#
# While the codex instance's reviews are limited (`review-check`'s reading of the same
# quota file), a posted block carries one more line after the Quota lines: `Codex
# reviews: paused until <reset>, 5 hour floor` or `..., weekly floor` while a bucket is
# under its floor, `Codex reviews: large diffs only, behind pace` while the weekly bucket
# is behind pace. The instance is the one codex instance whose status is `available`
# (`codex_available`, as `review-check` picks it): with more than one it prints no such
# line, since `review-check` cannot choose between them either. It is no row, so it
# never makes a block post.
#
# With --instance <id>, the provider instance the super agent's own thread runs on
# (`providerInstanceId` of `t3 thread show $T3CODE_THREAD_ID`), a posted block ends with
# `Super agent on <id>`, after any Quota lines. Like them it never makes a block post.
#
# While the owner is away or in off hours (`sa_posture`, lib/posture.sh, from the posture file
# beside the ledger and the fleet file's work week and hours), a run without --digest prints no
# block and stores no row or acknowledgement: `away` carries the away line (`Away since 13:50:
# 2 need you, 4 merged, 2 launched, 1 failed`, or `Off hours since 18:00: ...`), the running
# totals since the posture began in that order, a zero left out, `1 needs you`. In off hours
# no need is raised; an away raises and marks as usual. The first --digest after the owner
# is back (the posture present, and the stretch they were away or off ended after the
# ledger's `status.digest_at`), which the morning report is, opens with
# `**Back after 3 h 10 min: 3 need you, 4 merged, 2 launched, 1 failed.**`, the open needs
# in full, a `Since 13:50` section (its Merged, Launched and Failed rows, one left out when
# empty), then the digest's other rows, its Merged row being in Since. Every digest stamps
# `digest_at`; a digest in a held posture, or with nothing to report back, is the plain one.
#
# stdout: {block, changed, raised: [{key, action, class, reminder}], no_change[, away]}: `block` the
#         text to post ("" when nothing changed and no digest was asked, or when
#         a digest finds nothing open), `changed` true when the needs or a row
#         differ from the last printed block, `raised` the needs this block
#         alerts (`reminder` false) or reminds (true), `no_change` the no-change line
#         (`No change: 1 needs you, 3 running, 2 waiting`, a zero count left out),
#         `away` the away line to post in place of the block, present only on a run
#         without --digest while away or in off hours, when `block` is ""
# exit: 0 a block or none · 2 usage, an unreadable or wrong-shaped ledger,
#       --quota or posture file, an unreadable or wrong-shaped --fleet file (an
#       absent one reads as Mon to Fri, the default hours), or a write that failed
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$(dirname "${BASH_SOURCE[0]}")/status.d/away.sh" || sa_tooling "cannot source status.d/away.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/need-thread.sh" || sa_tooling "cannot source lib/need-thread.sh"

usage='usage: status --ledger <file> [--quota <file>] [--instance <id>] [--fleet <file>] [--digest]'
sa_help "$usage" "$@"
ledger='' digest=false quota='' instance='' fleet=$sa_default_fleet
while [ $# -gt 0 ]; do
  case $1 in
    --digest) digest=true; shift; continue ;;
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2 ;;
    --quota) sa_flag_value "$usage" "${2:-}"; quota=$2 ;;
    --instance) sa_flag_value "$usage" "${2:-}"; instance=$2 ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2 ;;
    *) sa_tooling "$usage" ;;
  esac
  shift 2
done
[ -n "$ledger" ] || sa_tooling "$usage"
# Under the lock from the read to the marks, so two runs never raise the same need.
sa_lock "$ledger"; sa_read "$ledger"
qdoc=null
if [ -n "$quota" ]; then
  sa_quota_file "$quota"
  qdoc=$(cat "$quota")
fi
wh=$(sa_week_hours "$fleet") || { printf '%s\n' "$wh"; exit 2; }
week=$(jq -c .week <<<"$wh")
posture=$(sa_posture "$ledger" "$fleet") || { printf '%s\n' "$posture"; exit 2; }

# The rows as the ledger holds them now: {rows: {"Needs you" (the needs-you message),
# Merged, Finished, Running, Yours, Waiting, "Reviewer limit"} (one absent when empty),
# merged_keys, finished_keys, raised}.
now=$(jq -c --argjson now "$(sa_now_s)" --argjson week "$week" "$sa_jq_norm$sa_jq_waiting$sa_jq_open$sa_jq_needs$sa_jq_links"'
  def tlabel: (if .kind == "task" then "\(.key) (task)" else link(.repo; .number) end) + (if .adopted == true then " (adopted)" else "" end);
  def row($name; $items; $sep): if ($items | length) == 0 then {} else {($name): "\($name) (\($items | length)): \($items | join($sep))"} end;
  def state: if .observed.gate == true then "at its merge gate"
    elif .observed.pr.state == "open" then "in review"
    elif .stage == "launched" then "launched"
    elif .stage == "at-rest" then "at rest" else .stage end;
  def raise($r): {key, action, class: (if need_blocking then "blocking" else "offer" end), reminder: $r};
  if all((.needs // [])[]; (.key | type) == "string" and (.action | type) == "string") then . else error("needs") end
  | (.status.merged_ack // []) as $ack
  | [.entries[] | select((.kind // "ship") == "ship" and (.stage | IN("merged", "settled"))
      and (.key as $k | $ack | map(norm_repo) | index($k | norm_repo) | not))] as $merged
  | (.status.finished_ack // []) as $fack
  | [.entries[] | select(.kind == "task" and .stage == "settled" and .result != null
      and ("\(.key) \(.settled_at)" as $f | $fack | index($f) | not))] as $finished
  | [.entries[] | select((.stage | IN("launched", "running", "at-rest")) and (.owner_run != true))] as $running
  | {rows: (((.needs // []) as $n | if ($n | length) > 0 then {"Needs you": ($n | needs_text)} else {} end)
      + row("Merged"; [$merged[] | "\(link(.repo; .number))" + (if .observed.pr.number then " PR [\(.observed.pr.number)](https://github.com/\(.repo)/pull/\(.observed.pr.number))" else "" end)]; ", ")
      + row("Finished"; [$finished[] | "\(.key): \(.result)"]; "; ")
      + row("Running"; [$running[]
          | "\(tlabel) \(state)" + (if .instance_id then " on \(.instance_id)" else "" end) + (if .steered == true then " (you spoke last)" else "" end)]; ", ")
      + row("Yours"; [.entries[] | select(.owner_run == true and is_open)
          | "\(tlabel) \(if .observed.pr.state == "open" then "PR open" elif .observed.pr.state == "merged" then "PR merged" elif .observed.pr.state == "closed" then "PR closed" else "no PR" end), yours for \(
            (((.owner_run_since // .updated_at) | sub("[.][0-9]+Z$"; "Z") | fromdateiso8601) as $s | (($now - $s) / 86400 | floor)) as $d
            | if $d < 1 then "under a day" elif $d == 1 then "1 day" else "\($d) days" end)"]; ", ")
      + row("Waiting"; [waiting_list[] | .key | keylink]; ", ")
      + row("Reviewer limit"; [(.review_limits // [])[] | "\(.repo) merging on the fallback reviewer only (\(.reviewer) hit its usage limit at \(.since))"]; "; ")),
     counts: {needs: ((.needs // []) | length),
       running: ($running | length),
       waiting: (waiting_list | length)},
     merged_keys: [$merged[].key], finished_keys: [$finished[] | "\(.key) \(.settled_at)"],
     raised: [(.needs // [])[] | need_alerted as $al
       | if $al == null then raise(false)
         elif need_blocking and .reminded == null
           and working_seconds($al | sub("[.][0-9]+Z$"; "Z") | fromdateiso8601; $now; $week) >= 4 * 3600 then raise(true)
         else empty end]}' <<<"$doc") \
  && [ -n "$now" ] || sa_tooling "$ledger: needs, waiting and entries are not the shapes status reads"

# A held posture (away, off hours) prints the away line, never the block, and stores no row
# for the return digest. Only a quiet one (off hours) raises no need, a digest's included.
hold=false away=null ret=null store=true
if [ "$(jq -r .kind <<<"$posture")" != present ] && ! $digest; then
  hold=true store=false away=$(sa_away_line "$posture" "$doc")
fi
[ "$(jq -r .quiet <<<"$posture")" != true ] || now=$(jq -c '.raised = []' <<<"$now")

printed=$(jq -ec '(.status // {}) as $s | if ($s | type) == "object" and (($s.merged_ack // []) | type) == "array" and (($s.finished_ack // []) | type) == "array" then $s.rows // {} else error end' <<<"$doc") \
  || sa_tooling "$ledger: status is not an object with merged_ack and finished_ack arrays"
changed=$(jq -r --argjson p "$printed" '.rows != $p' <<<"$now")
# A digest prints every row; a plain run only the rows that differ from the last
# block, a row that emptied as `<row>: none` (bar Merged and Finished, which empty by
# being listed). A need to raise prints the needs whatever changed.
# The recurring checks, a row of the digest alone: never stored, so they make no block post.
if $digest; then ret=$(sa_return_digest "$posture" "$doc" "$(jq -c .rows <<<"$now")"); fi
checks=$(jq -r '[(.checks // {})[] | "\(.key) every \(.every)m, \(.condition.kind)\(if .condition.value == null then "" else " \(.condition.value)" end), \(
    if .ends == "first-fire" then "ends on its first changed or crossed fire" else "until unchecked" end), expires \(.expires[:10]): \(.command | join(" "))"]
  | if length == 0 then "" else "Checks (\(length)): \(join("; "))" end' <<<"$doc")
block=$(jq -r --argjson d "$digest" --argjson p "$printed" --argjson q "$qdoc" --argjson ret "$ret" --arg inst "$instance" --arg checks "$checks" --argjson nowS "$(sa_now_s)" "$sa_quota_jq"'
  def pct: if . == null then "unknown" else "\((. * 100) | round)%" end;
  def bucket($p; $w): (if $w == "5h" then $p | five_bucket
    else [$p.buckets[]? | select(.window == "weekly" and (if $p.driver == "claude" then .id == "week" elif $p.driver == "pi" then ((.group // "") | startswith("Claude")) else true end))] | first end) | .remaining;
  . as $now
  | $now.rows["Needs you"] as $nt
  | [if $d or ($now.raised | length) > 0 then $nt // empty
     elif $nt == $p["Needs you"] then empty
     else $nt // "Nothing needs you now." end] as $needs
  | ([("Merged", "Finished", "Running", "Yours", "Waiting", "Reviewer limit") as $n
      | if $d then (if $ret != null and $n == "Merged" then empty else $now.rows[$n] // empty end)
        elif $now.rows[$n] == $p[$n] then empty
        elif $now.rows[$n] != null then $now.rows[$n]
        elif $n == "Merged" or $n == "Finished" then empty
        else "\($n): none" end] + (if $d and $checks != "" then [$checks] else [] end)) as $rows
  | ([($q.providers // {}) | to_entries[] | "Quota \(.key): weekly \(bucket(.value; "weekly") | pct), 5 hour \(bucket(.value; "5h") | pct)"]) as $qlines
  | (($q.providers // {}) | codex_available) as $cx
  | ([if ($cx | length) != 1 then empty else ($cx[0].value | limit_state(($q.floors // {}); $nowS)) as $s
      | if $s.hit == "five_hour" then "Codex reviews: paused until \($s.five.resets // "its reset"), 5 hour floor"
        elif $s.hit == "weekly" then "Codex reviews: paused until \($s.weekly.resets // "its reset"), weekly floor"
        elif $s.pace.pace == "behind" then "Codex reviews: large diffs only, behind pace" else empty end end]) as $clines
  | ([$rows + $qlines + $clines + (if $inst == "" then [] else ["Super agent on \($inst)"] end) | join("\n")]) as $rest
  | if $ret != null then ([$ret.head] + $needs + [$ret.since] + $rest | map(select(. != "")) | join("\n\n"))
    elif ($needs + $rows | length) > 0 then
      $needs + ([$rows + $qlines + $clines + (if $inst == "" then [] else ["Super agent on \($inst)"] end) | join("\n")] | map(select(. != "")))
      | join("\n\n")
    else "" end' <<<"$now") \
  || sa_tooling "$quota: not a quota read"
! $hold || block=''

# What the next run compares with. A printed block counts its Merged tickets as
# listed, so the next block lists only the merges since: the stored rows are the
# ones left after that. A raised need takes a line in the alert log, then its alert
# or reminder mark: a log that cannot be written leaves the need unmarked, so the
# next run raises it again.
if [ -n "$block" ] || { $hold && [ "$(jq '.raised | length' <<<"$now")" -gt 0 ]; }; then
  at=$(jq -rn --argjson s "$(sa_now_s)" '$s | todate')
  # a line written while away carries `away: true`, the denominator of the scorecard's `needs.away`
  jq -c --arg at "$at" --argjson away "$([ "$(jq -r .kind <<<"$posture")" = away ] && echo true || echo false)" \
    '.raised[] | {at: $at, event: (if .reminder then "reminder" else "alert" end), key, action, class} + (if $away then {away: true} else {} end)' <<<"$now" \
    >>"$(dirname "$ledger")/needs-alerts.jsonl" || sa_tooling "$(dirname "$ledger")/needs-alerts.jsonl: cannot append"
  # every digest stamps `digest_at`, which the return digest compares with when the owner came back
  sa_update "$ledger" "$sa_jq_norm"'(if $store then .status = {rows: ($n.rows | del(.Merged, .Finished)), merged_ack: ((.status.merged_ack // []) + $n.merged_keys | unique),
      finished_ack: ((.status.finished_ack // []) + $n.finished_keys | unique)}
      + (if $dg then {digest_at: $ds} elif .status.digest_at != null then {digest_at: .status.digest_at} else {} end) else . end)
    | if ($n.raised | length) > 0 then .needs = [(.needs // [])[] | . as $x
        | ([$n.raised[] | select((.key | norm_repo) == ($x.key | norm_repo) and .action == $x.action)] | first) as $r
        | if $r == null then . elif $r.reminder then .reminded = $at else .alerted = $at end] else . end' --argjson n "$now" --arg at "$at" --argjson store "$store" --argjson dg "$digest" --argjson ds "$(sa_now_s)"
  # while away, a blocking need raised also starts its need thread (lib/need-thread.sh decides)
  if [ "$(jq -r .kind <<<"$posture")" = away ]; then
    # its write is done: the lock is let go before each start, as nt_poll does
    while IFS=$'\t' read -r k r; do sa_unlock; nt_raise "$k" "$r"; done < <(jq -r '.raised[] | select(.class == "blocking") | [.key, .reminder] | @tsv' <<<"$now")
  fi
fi

# The no-change line: the need count first (the one part the owner can act on), a zero
# count left out, and no clock time, since the message carries its own.
jq -c --arg b "$block" --argjson c "$changed" --argjson a "$away" '{block: $b, changed: $c, raised,
  no_change: ([(.counts.needs | select(. > 0) | "\(.) needs you"), (.counts.running | select(. > 0) | "\(.) running"),
    (.counts.waiting | select(. > 0) | "\(.) waiting")] | if length == 0 then "No change" else "No change: \(join(", "))" end)}
  + (if $a == null then {} else {away: $a} end)' <<<"$now"
