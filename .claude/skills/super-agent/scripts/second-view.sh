#!/usr/bin/env bash
# A second view of a design document: the same brief answered by two vendors that cannot see
# each other's answer, merged into one comment that sorts every point into what both raised,
# what only one raised and where they disagree (#1393). Each reader is a `text-job`, in its
# own read-only scratch worktree, on its own account; the merge is a third `text-job` that sees
# the points and their ids, never the vendors. The numbers (points, readers, spend, what the
# owner then took) are the trial table, beside the ledger.
#
#   second-view due --ledger <file> --fleet <file> --quota <file>
#   second-view run --doc <file> --label <text> --brief critique|take --key <doc key> --repo <dir>
#                   --ledger <file> --fleet <file> --quota <file> [--on <owner/name>#<n>]
#                   [--routed owner|route] [--third <instance>]
#   second-view take <point> --ledger <file> [--view <n>]
#   second-view trial --ledger <file>
#
# Files beside the ledger: `second-views.jsonl`, the trial table, one JSON line per event
# (`skipped` {at, event, key, task, reason}, `failed` {at, event, key, reason}, `view` {at, event,
# view, key, label, trial, one_view, where, readers: {A: {vendor, instance, model}, ...}, points:
# {shared, only_A, only_B, disagree}, ids: {<id>: <section>}, spent: {<instance>: <weekly points
# or null>}}, `taken` {at, event, view, point, section}); and `second-views/<n>/` per view (the
# input, each reader's answer and points, the merge answer, `comparison.md`), a failed run's
# files kept in `second-views/failed-<time>-<pid>/`. `<n>` counts views from 1.
# `due` lists a settled design task, not headless, whose Result is a spec or an ADR (the word
# `spec` or `ADR`, or a `/adr/` link; the link is the last word), once per document key, when the
# quota passes: a codex instance ahead of its weekly pace and over both floors, and a claude
# instance over its floors. A document that fails the test is written as `skipped`, and a table line of
# any event (a failed one too) keeps its key from being listed again. `run` refuses a --doc over
# 100000 bytes (one argument must carry it) and, with `--routed route` (an automatic view), a key
# the table holds. Reader A is the claude instance with the most weekly quota left, B the codex
# instance passing the `due` test (`sv_pick`, the one test), else the grok stand-in; a failed
# codex read is replaced once by grok. A read is its first 7 numbered lines. With one read left
# the comment is that read alone, headed `One view only`, and not in the trial. Otherwise the
# merge answer must hold every id exactly once, in a group the letters allow, or nothing is
# posted. The trial runs for views of exactly the two reads A and B, never one with `--third`,
# until 8 exist or the first is 6 weeks old; only a trial view's `take` is recorded.
#
# stdout: `due` {due: [{task, key, link, on, label}], skipped: [{task, key, reason}]}; `run` {view,
#         key, where, one_view, points, trial}, `where` the comment's URL or the comparison file;
#         `take` {recorded, view, point, section}, or {recorded: false, reason} for a view outside the
#         trial; `trial` {views: [{view, key, at, points, taken, spent}], ended}; any failure {error}
# exit: 0 ok, a view posted, or a view outside the trial answered · 1 no claude reader, no read
#       survived, the merge answer failed its check, the comment was not posted, a point the view
#       lacks, or the comment is posted but answered no URL, or its table line or ledger entry
#       failed (posted already)
#       · 2 usage, a --doc that is missing or over 100000 bytes, a key already viewed
#       (`--routed route`), a quota read that is no quota read, a fleet with no routes.design
#       row, pull requests `due` cannot read, a view directory or file that cannot be written, or
#       an unreadable trial table
# shellcheck disable=SC2034,SC2154  # the flags and sv_jq are read by the arms in second-view.d, sourced below; the jq defs come from _lib.sh
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
d=$(dirname "${BASH_SOURCE[0]}")/second-view.d

usage='usage: second-view due --ledger <file> --fleet <file> --quota <file> | run --doc <file> --label <text> --brief critique|take --key <doc key> --repo <dir> --ledger <file> --fleet <file> --quota <file> [--on <owner/name>#<n>] [--routed owner|route] [--third <instance>] | take <point> --ledger <file> [--view <n>] | trial --ledger <file>'
sa_help "$usage" "$@"
cmd=${1:-}; [ $# -gt 0 ] && shift
ledger='' fleet='' quota='' doc_file='' label='' brief='' key='' repo='' on='' routed=owner third='' view='' point=''
case $cmd in take) point=${1:-}; [ $# -gt 0 ] && shift ;; esac
while [ $# -gt 0 ]; do
  case $1 in
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2 ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2 ;;
    --quota) sa_flag_value "$usage" "${2:-}"; quota=$2 ;;
    --doc) sa_flag_value "$usage" "${2:-}"; doc_file=$2 ;;
    --label) sa_flag_value "$usage" "${2:-}"; label=$2 ;;
    --brief) sa_flag_value "$usage" "${2:-}"; case $2 in critique|take) brief=$2 ;; *) sa_tooling "$usage" ;; esac ;;
    --key) sa_flag_value "$usage" "${2:-}"; key=$2 ;;
    --repo) sa_flag_value "$usage" "${2:-}"; repo=$2 ;;
    --on) sa_flag_value "$usage" "${2:-}"; case $2 in */*#[0-9]*) on=$2 ;; *) sa_tooling "$usage" ;; esac ;;
    --routed) sa_flag_value "$usage" "${2:-}"; case $2 in owner|route) routed=$2 ;; *) sa_tooling "$usage" ;; esac ;;
    --third) sa_flag_value "$usage" "${2:-}"; third=$2 ;;
    --view) sa_flag_value "$usage" "${2:-}"; sa_window_flag "$usage" "$2"; view=$2 ;;
    *) sa_tooling "$usage" ;;
  esac
  shift 2
done
[ -n "$ledger" ] || sa_tooling "$usage"
state=$(dirname "$ledger") table=$(dirname "$ledger")/second-views.jsonl

# sv_at: the time now, as the table writes it.
sv_at() { date -u -d "@$(sa_now_s)" +%Y-%m-%dT%H:%M:%SZ; }
# sv_table: the trial table as one JSON array, refused when a line is no object.
sv_table() {
  [ -f "$table" ] || { printf '[]'; return 0; }
  jq -cs 'if all(.[]; type == "object") then . else error("not objects") end' "$table" 2>/dev/null || sa_tooling "$table: not JSON lines of objects"
}
# sv_append <json> [<posted message>]: one line on the table; a failed write is tooling, or, with the
# second argument (the comment is already up), an exit 1 with that message.
sv_append() {
  mkdir -p "$state" && printf '%s\n' "$1" >> "$table" && return
  [ -z "${2:-}" ] || sa_fail "$2"
  sa_tooling "cannot write $table"
}
# sv_held <key> <table JSON array>: whether the table holds a line for that key, any event.
sv_held() { jq -e --arg k "$1" "$sa_jq_norm"'any(.[]; (.key // "" | norm_repo) == ($k | norm_repo))' <<<"$2" >/dev/null; }
# sv_pick <driver> <ahead: true|false>: the quota read's instance of that driver that is available,
# signed in and over its floors (and, with ahead, ahead of its weekly pace), the one with the most
# of its week left, as {id}; else {reason}, why none passes. `due` and `run` both ask it, so a
# document `due` lists is one `run` can read.
sv_pick() {
  jq -c --arg d "$1" --argjson ahead "$2" --argjson now "$(sa_now_s)" "$sa_quota_jq"'(.floors // {}) as $fl
    | (.providers | driver_instances($d)) as $all
    | (.providers | driver_available($d) | map(select(.value.auth != "failed") | {id: .key, s: (.value | limit_state($fl; $now))})) as $av
    | ($av | map(select(.s.hit == null))) as $over
    | ($over | map(select(($ahead | not) or .s.pace.pace == "ahead"))) as $ok
    | if ($ok | length) > 0 then {id: ($ok | sort_by(-(.s.weekly.remaining // -1)) | .[0].id)}
      elif ($all | length) == 0 then {reason: "no \($d) instance"}
      elif ($av | length) == 0 then {reason: "\($d) unavailable"}
      elif ($over | length) == 0 then {reason: "under the \($av[0].s.hit) floor"}
      else {reason: "behind pace"} end' "$quota"
}
# sv_id <driver> <ahead>: sv_pick's instance id, empty when none passes; fails, printing nothing,
# when the quota read cannot be judged.
sv_id() { local p; p=$(sv_pick "$@") && [ -n "$p" ] && jq -r '.id // empty' <<<"$p"; }
# sv_grok: the quota read's first grok instance, empty when it has none.
sv_grok() { jq -r "$sa_quota_jq"'[.providers | driver_instances("grok")[].key][0] // empty' "$quota"; }
# sv_jq: the trial's own rule, over the table as an array: a trial view is a view the
# table recorded as one (exactly two reads, no --third), and the trial has ended with 8 of them
# or once the first is 6 weeks old.
sv_jq='def trial_views: [.[] | select(.event == "view" and .trial == true)];
  def trial_ended($now): trial_views as $t | ($t | length) >= 8 or (($t | length) > 0 and ($now - ($t[0].at | fromdateiso8601)) >= 3628800);'

case $cmd in
  due) source "$d/due.sh" && sv_due ;;
  run) source "$d/run.sh" && sv_run ;;
  take|trial) source "$d/take.sh" && "sv_$cmd" ;;
  *) sa_tooling "$usage" ;;
esac
