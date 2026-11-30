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
# quota passes: a codex instance that `route --job design` picks and that is ahead of its weekly
# pace, and a claude instance it picks (each judged on its design model's weekly bucket, as routing
# does, so `week-opus` spent skips a claude instance whose `week` has headroom). A document that fails
# the test is written as `skipped` with `route`'s own reason (such as `weekly under the weekly
# reserve 0.05`, `5 hour bucket under the 5 hour floor 0.1`), `route false`, `behind pace`,
# `no codex instance`, `codex unavailable` or `no claude reader`, and a table line of
# any event (a failed one too) keeps its key from being listed again. `run` refuses a --doc over
# 100000 bytes (one argument must carry it) and, with `--routed route` (an automatic view), a key
# the table holds. Reader A is the claude instance with the most weekly quota left, B the codex
# instance passing the `due` test (`sv_pick`, the one test), else the grok stand-in; a failed
# codex read is replaced once by grok. An instance whose fleet provider has `route: false` is
# never an automatic reader A or B, the grok stand-in included: only `--third` reads on it.
# A read is its first 7 numbered lines. With one read left the comment is that read alone,
# headed `One view only`, and not in the trial. Otherwise the merge answer must hold every id
# exactly once, in a group the letters allow, or nothing is posted. The trial runs for views of
# exactly the two reads A and B, never one with `--third`, until 8 exist or the first is 6 weeks
# old; only a trial view's `take` is recorded.
#
# stdout: `due` {due: [{task, key, link, on, label}], skipped: [{task, key, reason}]}; `run` {view,
#         key, where, one_view, points, trial}, `where` the comment's URL or the comparison file;
#         `take` {recorded, view, point, section}, or {recorded: false, reason} for a view outside the
#         trial (`not in the trial`) or a point already taken from that view (`already taken`); `trial` {views: [{view, key, at, points, taken, spent}], ended}; any failure {error}
# exit: 0 ok, a view posted, or a view outside the trial answered · 1 no claude reader, no read
#       survived, the merge answer failed its check, the comment was not posted or may be (the post
#       and its read-back both failed), a point the view
#       lacks, or the comment is posted but answered no URL, or its table line or ledger entry
#       failed (posted already)
#       · 2 usage, a --doc that is missing or over 100000 bytes, a key already viewed
#       (`--routed route`), a quota read that is no quota read, a fleet with no routes.design
#       row, pull requests `due` cannot read, a view directory or file that cannot be written, or
#       an unreadable trial table
# shellcheck disable=SC2034,SC2154  # the flags and sv_jq are read by the arms in second-view.d, sourced below; the jq defs come from _lib.sh
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
sd=$(dirname "${BASH_SOURCE[0]}")
d=$sd/second-view.d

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
# signed in, not kept out of routing (`route: false`), and that `route` would pick for the design
# job (its model's weekly bucket, its floors: `route` judges them) and, with ahead, is ahead of its
# weekly pace; the one with the most of its week left, as {id}; else {reason}, why none passes
# (`route`'s own skip text, `route false`, else "behind pace"). `due` and `run` both ask it, so a
# document `due` lists is one `run` can read. Fails, printing nothing, when `route` or jq cannot answer.
sv_pick() {
  local info id r off rows='[]'
  off=$(jq -c "$sa_jq_route_off"'route_off' "$fleet") || return 1
  info=$(jq -c --arg d "$1" "$sa_quota_jq"'{all: (.providers | driver_instances($d) | length),
    ids: [.providers | driver_available($d)[] | select(.value.auth != "failed") | .key]}' "$quota") || return 1
  [ "$(jq .all <<<"$info")" -gt 0 ] || { jq -cn --arg d "$1" '{reason: "no \($d) instance"}'; return; }
  [ "$(jq '.ids | length' <<<"$info")" -gt 0 ] || { jq -cn --arg d "$1" '{reason: "\($d) unavailable"}'; return; }
  while IFS= read -r id; do
    # `--instance` lifts route's `route: false` skip, which still holds for a reader nobody named
    if jq -e --arg id "$id" 'index($id) != null' <<<"$off" >/dev/null; then
      rows=$(jq -c --arg id "$id" '. + [{id: $id, rem: -1, ok: false, why: "route false"}]' <<<"$rows"); continue
    fi
    r=$(bash "$sd/route.sh" --job design --instance "$id" --fleet "$fleet" --quota "$quota") || return 1
    rows=$(jq -c --argjson r "$r" --arg id "$id" --argjson ahead "$2" '. + [{id: $id, rem: ($r.bucket.remaining // -1),
      ok: ($r.instance_id == $id and (($ahead | not) or $r.pace == "ahead")),
      why: (if $r.instance_id == null then ($r.reason | ltrimstr("no instance can launch: \($id) ")) else "behind pace" end)}]' <<<"$rows") || return 1
  done < <(jq -r '.ids[]' <<<"$info")
  jq -c 'if any(.[]; .ok) then {id: (map(select(.ok)) | sort_by(-.rem) | .[0].id)}
    else {reason: (map(.why) | if index("behind pace") then "behind pace" else .[0] end)} end' <<<"$rows"
}
# sv_id <driver> <ahead>: sv_pick's instance id, empty when none passes; fails, printing nothing,
# when the quota read cannot be judged.
sv_id() { local p; p=$(sv_pick "$@") && [ -n "$p" ] && jq -r '.id // empty' <<<"$p"; }
# sv_grok: the quota read's first grok instance, one the fleet file keeps out of routing
# (`route: false`) last, so `sv_read` refuses the stand-in only when every grok instance is off;
# empty when it has none.
sv_grok() {
  jq -r --argjson off "$(jq -c "$sa_jq_route_off"'route_off' "$fleet")" "$sa_quota_jq"'
    [.providers | driver_instances("grok")[].key] | sort_by(IN($off[])) | .[0] // empty' "$quota"
}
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
