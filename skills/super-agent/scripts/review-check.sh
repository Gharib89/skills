#!/usr/bin/env bash
# Decide whether one Codex review request goes out, from the saved quota read and
# the PR's size. It is a ship profile's `Quota-check:` command (`request-review`
# runs it with the PR number as its last argument, from the checkout's top), so a
# request that the quota would refuse or waste is never posted. Ship knows nothing
# of Codex: this script is the only place the rule lives.
#
#   review-check [--quota <file>] [--fleet <file>] [--instance <id>] [--log <file>] <pr>
#
# --quota is the read `quota --save` keeps (default `super-agent/quota.json` under
# `$XDG_STATE_HOME`); a read older than 30 minutes by its `read_at` (`SA_NOW` pins
# the clock) is replaced by a fresh `quota --fleet <fleet>` read, not saved. --fleet
# defaults to the fleet file under `$XDG_CONFIG_HOME`. The instance is the read's
# codex one whose status is `available` (`codex_available`, as `status` picks it):
# --instance names it, and several with none named exits 2 naming them.
# The PR's changed lines are `gh pr view <pr> --json headRefOid,additions,deletions`, run
# in the caller's checkout, whose HEAD the PR's head must match. The four steps, in order, on that instance:
#   1 floor    its 5 hour bucket under its 5 hour floor, or its weekly bucket under
#              its weekly reserve (0 inside the hour before the weekly reset): skip,
#              the reason naming the floor and, for the 5 hour one, when it resets
#   2 large    a diff of 270 lines or more: request. 270 is the median changed lines
#              of the PRs measured for #1392: a large diff is worth a review whenever
#              the quota can pay for one
#   3 pace     a smaller diff: request only while the weekly bucket is ahead of pace
#              (remaining at least the share of the week left; no reset time counts
#              as on pace), else skip, so spare quota goes to the diffs that gain most
#   4 refused  a request that steps 2 or 3 would send, with a bucket at 0 remaining,
#              is one the reading says the reviewer would refuse: skip
# The floors are the instance's own (`inst_floors` in lib/limit.sh, the ones `route`
# skips by). Every decision is one line in `review-checks.jsonl` beside the quota
# file (--log), {at, repo, pr, lines, size, instance, verdict, step, reason}, which
# the scorecard's weekly review reads; a check that cannot decide logs `unchecked`.
#
# stdout: one JSON object, {verdict, step, reason, lines, size, instance} for a decision
#         (`verdict` request or skip) and {verdict: "unchecked", reason} when it cannot
#         decide ({error} on a usage error); the last line is what `request-review`
#         keeps as the check's `line`
# exit: 0 request · 1 skip · 2 cannot decide (no usable quota read, no codex instance
#       or an ambiguous one, the PR's size unreadable, or a usage error): the caller
#       requests anyway, since a check that cannot read must not cost a review
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"verdict":"unchecked","reason":"cannot source _lib.sh"}\n'; exit 2; }

usage='usage: review-check [--quota <file>] [--fleet <file>] [--instance <id>] [--log <file>] <pr>'
sa_help "$usage" "$@"
state=${XDG_STATE_HOME:-$HOME/.local/state}/super-agent
quota=$state/quota.json fleet=$sa_default_fleet log='' named='' pr=''
while [ $# -gt 0 ]; do
  case $1 in
    --quota) sa_flag_value "$usage" "${2:-}"; quota=$2; shift 2 ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2; shift 2 ;;
    --instance) sa_flag_value "$usage" "${2:-}"; named=$2; shift 2 ;;
    --log) sa_flag_value "$usage" "${2:-}"; log=$2; shift 2 ;;
    -*) sa_tooling "$usage" ;;
    *) [ -z "$pr" ] || sa_tooling "$usage"; pr=$1; shift ;;
  esac
done
case $pr in ''|*[!0-9]*) sa_tooling "$usage" ;; esac
[ -n "$log" ] || log=$(dirname "$quota")/review-checks.jsonl
now=$(sa_now_s)

# record <verdict> <step> <reason> [lines] [size] [instance]: the decision as a log line when the
# log's folder exists, then its answer on stdout (the log line without the time and repo; an
# unchecked one only its verdict and reason). The log is a record, so a failed append is said
# on stderr and never changes the answer.
record() {
  local repo entry
  repo=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null) || repo=''
  entry=$(jq -cn --argjson now "$now" --arg repo "$repo" --argjson pr "$pr" --arg v "$1" --arg st "$2" --arg r "$3" \
    --argjson lines "${4:-null}" --arg size "${5:-}" --arg inst "${6:-}" \
    '{at: ($now | todate), repo: (if $repo == "" then null else $repo end), pr: $pr, lines: $lines,
      size: (if $size == "" then null else $size end), instance: (if $inst == "" then null else $inst end),
      verdict: $v, step: (if $st == "" then null else $st end), reason: $r}')
  if [ -d "$(dirname "$log")" ]; then
    printf '%s\n' "$entry" >>"$log" || printf 'review-check: cannot append to %s\n' "$log" >&2
  fi
  jq -c 'if .verdict == "unchecked" then {verdict, reason} else {verdict, step, reason, lines, size, instance} end' <<<"$entry"
}
# unchecked <reason>: the check cannot decide, so the caller requests (exit 2).
unchecked() { record unchecked '' "$1"; exit 2; }

# The read: the saved one while it is under 30 minutes old, else a fresh one.
read_doc=$(jq -ec --argjson n "$now" 'select((.providers | type) == "object" and ((.read_at // "") | try fromdateiso8601 catch 0) > $n - 1800)' "$quota" 2>/dev/null) || read_doc=''
if [ -z "$read_doc" ]; then
  [ -f "$fleet" ] || unchecked "no quota read under 30 minutes old at $quota and no fleet file at $fleet to take one"
  read_doc=$(bash "$(dirname "${BASH_SOURCE[0]}")/quota.sh" --fleet "$fleet" 2>/dev/null) \
    || unchecked "the fresh quota read from $fleet failed"
fi

sel=$(jq -r --arg n "$named" "$sa_quota_jq"'[.providers | codex_available[] | select($n == "" or .key == $n) | .key] | join(" ")' <<<"$read_doc")
case $sel in
  '') unchecked "$(jq -r --arg n "$named" '[.providers | to_entries[] | select((.value.driver // .key) == "codex" and ($n == "" or .key == $n))
        | "\(.key) quota unread: \(.value.reason // .value.status)"]
      | if length == 0 then "no codex instance\(if $n == "" then "" else " named \($n)" end) in the quota read" else join("; ") end' <<<"$read_doc")" ;;
  *' '*) unchecked "several available codex instances in the quota read (${sel// /, }): name one with --instance" ;;
esac

read -r head stat < <(gh pr view "$pr" --json headRefOid,additions,deletions -q '"\(.headRefOid) \(.additions + .deletions)"' 2>/dev/null)
[ "${stat:-x}" -ge 0 ] 2>/dev/null || unchecked "cannot read PR $pr's changed lines with gh"
# The host can still answer for the previous head just after a push, and sizing that
# stale diff could skip a review the current one earns, so a head other than the
# checkout's is no reading.
local_head=$(git rev-parse -q --verify HEAD) || local_head=""
[ -z "$local_head" ] || [ "$head" = "$local_head" ] || unchecked "PR $pr's head ${head:0:8} is not the checkout's ${local_head:0:8}: the host may not have the push yet"

# One decision, the four steps over limit_state (lib/limit.sh).
decision=$(jq -c --arg i "$sel" --argjson lines "$stat" --argjson now "$now" "$sa_quota_jq"'
  def pc: "\((. * 100) | round)%";
  (.floors // {}) as $fl | .providers[$i] | limit_state($fl; $now) as $s
  | (if $lines >= 270 then "large" else "small" end) as $size
  | (if $s.hit == "five_hour" then
       {verdict: "skip", step: "floor", reason: "5 hour bucket at \($s.five.remaining | pc) is under its 5 hour floor \($s.floors.five_hour | pc), resets \($s.five.resets // "at an unknown time")"}
     elif $s.hit == "weekly" then
       {verdict: "skip", step: "floor", reason: "weekly bucket at \($s.weekly.remaining | pc) is under its weekly floor \($s.floors.weekly_reserve | pc)"}
     elif $size == "large" then
       {verdict: "request", step: "large", reason: "large diff, \($lines) lines: requested"}
     elif $s.pace.pace != "behind" then
       {verdict: "request", step: "pace", reason: "small diff, \($lines) lines, and the weekly bucket is ahead of pace: requested"}
     else
       {verdict: "skip", step: "pace", reason: "small diff, \($lines) lines, and the weekly bucket at \($s.weekly.remaining | pc) is behind pace: not requested"}
     end)
  | if .verdict == "request" and ($s.five != null and $s.five.remaining == 0 or $s.weekly != null and $s.weekly.remaining == 0)
    then {verdict: "skip", step: "refused", reason: "\(if $s.five != null and $s.five.remaining == 0 then "5 hour" else "weekly" end) bucket at 0: a request would be refused"}
    else . end
  | . + {size: $size}' <<<"$read_doc") || unchecked "the quota read for $sel is not the shape review-check reads"

verdict=$(jq -r .verdict <<<"$decision")
record "$verdict" "$(jq -r .step <<<"$decision")" "$(jq -r .reason <<<"$decision")" "$stat" "$(jq -r .size <<<"$decision")" "$sel"
[ "$verdict" = request ]
