# Usage limits, sourced by _lib.sh: a usage-limit stop's reset time for `sa_observe`, and
# the quota defs `route`, `review-check`, `status`, `second-view` and the scorecard review share.

# shellcheck disable=SC2034  # read by route.sh, review-check.sh, status.sh, second-view.sh and scorecard.d/review.sh
# sa_quota_jq: jq defs over a quota read, the one copy `route`, `review-check`, `status`,
# `second-view` and the scorecard review share (a second copy of the floors or the pace would let
# them disagree about when an instance is limited).
#   quota_read           true for a driver whose `quota` reads (cursor, grok and antigravity get no
#                        read, so route picks them only when the owner names one)
#   is_fraction          true for a number from 0 to 1, what every floor must be (`quota`, `setup` and
#                        `route` refuse one that is not)
#   fleet_floor_error    on a fleet file: null, or the refusal for a `five_hour_floor` or `weekly_reserve`
#                        outside 0 to 1 at the top or on a provider entry (the entry named)
#   driver_instances($d), driver_available($d)  on a quota read's `providers`: the instances of driver
#                        $d (driver `// key`), as entries, and those whose status is `available`
#   codex_available      driver_available("codex"), the ones `review-check` and `status` choose among
#   weekly_bucket, five_bucket  on a provider entry: its `week` bucket (else the weekly bucket with the
#                        most left) and its 5 hour bucket with the least left (null when it has none)
#   inst_floors($f)      on a provider entry: its {five_hour, weekly_reserve}, the entry's own
#                        `floors`, else the read's top-level `$f`, else 0.1 and 0.05
#   week_reserve($b; $f; $now)  the weekly reserve in force for bucket $b: 0 when it resets within
#                        3600 s (the last of a week's quota is spent), else $f.weekly_reserve
#   pace($b; $now)       {pace, margin}: `left` is the share of the week still to run until $b's
#                        `resets_at`; behind when $b.remaining is under it, else ahead; on pace
#                        (margin 0) with no reset
#   limit_state($fl; $now)  on a provider entry: {weekly, five, floors, hit, pace} from the two bucket
#                        defs above; `hit` null, or `five_hour` or `weekly` for the floor it is under
sa_quota_jq='def inst_floors($f): {five_hour: (.floors.five_hour // $f.five_hour // 0.1), weekly_reserve: (.floors.weekly_reserve // $f.weekly_reserve // 0.05)};
  def quota_read: IN("claude", "codex", "agy", "pi");
  def is_fraction: type == "number" and . >= 0 and . <= 1;
  def fleet_floor_error:
    def bad: [.five_hour_floor, .weekly_reserve | select(. != null) | select(is_fraction | not)] | length > 0;
    if bad then "five_hour_floor and weekly_reserve must be fractions 0 to 1"
    else first((.providers // {}) | to_entries[] | select(.value | objects | bad) | "\(.key): five_hour_floor and weekly_reserve must be fractions 0 to 1") // null end;
  def driver_instances($d): [to_entries[] | select((.value.driver // .key) == $d)];
  def driver_available($d): driver_instances($d) | map(select(.value.status == "available"));
  def codex_available: driver_available("codex");
  def weekly_bucket: [.buckets[]? | select(.window == "weekly")] | (map(select(.id == "week")) | first) // max_by(.remaining);
  def five_bucket: [.buckets[]? | select(.window == "5h")] | min_by(.remaining);
  def week_reserve($b; $f; $now): if ($b.resets_at | type) == "number" and $b.resets_at >= $now and $b.resets_at - $now <= 3600 then 0 else $f.weekly_reserve end;
  def pace($b; $now):
    if ($b.resets_at | type) != "number" then {pace: "on", margin: 0}
    else (($b.resets_at - $now) / 604800 | if . < 0 then 0 elif . > 1 then 1 else . end) as $left
      | {pace: (if $b.remaining < $left then "behind" else "ahead" end), margin: ($b.remaining - $left)} end;
  def limit_state($fl; $now):
    inst_floors($fl) as $f
    | weekly_bucket as $w | five_bucket as $s
    | {weekly: $w, five: $s, floors: $f,
       hit: (if $s != null and $s.remaining < $f.five_hour then "five_hour"
             elif $w != null and $w.remaining < week_reserve($w; $f; $now) then "weekly" else null end),
       pace: (if $w == null then {pace: "on", margin: 0} else pace($w; $now) end)};'

# sa_limit_reset: replaces `limit` in $obs with `limit_reset` (absent when null, so a rest with no limit keeps the old snapshot shape), the epoch of the next occurrence of the
# limit line's clock time in its zone after the thread's `rest_at`; null when the line names none or
# `date` cannot read it or the zone is unknown, which leaves an ordinary rest.
sa_limit_reset() {
  local time tz rest_s day reset_s
  time=$(jq -r '.limit.time // empty' <<<"$obs") tz=$(jq -r '.limit.tz // empty' <<<"$obs") rest_s=$(jq -r '.rest_at // empty' <<<"$obs")
  reset_s=null
  # `date` reads a zone it does not know as UTC, so only a zone with a zoneinfo file is trusted
  if [ -n "$time" ] && [ -n "$rest_s" ] && [ -f "/usr/share/zoneinfo/$tz" ]; then
    day=$(TZ=$tz date -d "@$rest_s" +%F 2>/dev/null) || day=''
    if [ -n "$day" ] && reset_s=$(TZ=$tz date -d "$day $time" +%s 2>/dev/null); then
      [ "$reset_s" -gt "$rest_s" ] || reset_s=$(TZ=$tz date -d "$day $time + 1 day" +%s 2>/dev/null) || reset_s=null
    else reset_s=null; fi
  fi
  obs=$(jq -c --argjson a "${reset_s:-null}" 'del(.limit) + (if $a == null then {} else {limit_reset: $a} end)' <<<"$obs")
}
