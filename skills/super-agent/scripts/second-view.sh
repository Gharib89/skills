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
# codex reader's quota passes: ahead of its weekly pace and over both floors. A document that
# fails the test is written as `skipped` and never listed again. `run` refuses a --doc over
# 100000 bytes (one argument must carry it) and, with `--routed route` (an automatic view), a key
# the table holds. Reader A is the claude instance with the most weekly quota left, B the codex
# instance passing the `due` test, else the grok stand-in; a failed codex read is replaced once
# by grok. A read is its first 7 numbered lines. With one read left the comment is that read
# alone, headed `One view only`, and not in the trial. Otherwise the merge answer must hold
# every id exactly once, in a group the letters allow, or nothing is posted. The trial runs for
# two-read views until 8 exist or the first is 6 weeks old; only a trial view's `take` is
# recorded.
#
# stdout: `due` {due: [{task, key, link, on, label}], skipped: [{task, key, reason}]}; `run` {view,
#         key, where, one_view, points, trial}, `where` the comment's URL or the comparison file;
#         `take` {recorded, view, point, section}, or {recorded: false, reason} for a view outside the
#         trial; `trial` {views: [{view, key, at, points, taken, spent}], ended}; any failure {error}
# exit: 0 ok, a view posted, or a view outside the trial answered · 1 no claude reader, no read
#       survived, the merge answer failed its check, the comment was not posted, or a point the view
#       lacks · 2 usage, a --doc that is missing or over 100000 bytes, a key already viewed
#       (`--routed route`), a quota read that is no quota read, or an unreadable trial table
# shellcheck disable=SC2034  # the flags and sv_jq are read by the arms in second-view.d, sourced below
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
# sv_append <json>: one line on the table.
sv_append() { mkdir -p "$state" && printf '%s\n' "$1" >> "$table" || sa_tooling "cannot write $table"; }
# sv_jq: the trial's own rule, over the table as an array: a trial view is a two-read view the
# table recorded as one, and the trial has ended with 8 of them or once the first is 6 weeks old.
sv_jq='def trial_views: [.[] | select(.event == "view" and .trial == true)];
  def trial_ended($now): trial_views as $t | ($t | length) >= 8 or (($t | length) > 0 and ($now - ($t[0].at | fromdateiso8601)) >= 3628800);'

case $cmd in
  due) source "$d/due.sh" && sv_due ;;
  run) source "$d/run.sh" && sv_run ;;
  take|trial) source "$d/take.sh" && "sv_$cmd" ;;
  *) sa_tooling "$usage" ;;
esac
