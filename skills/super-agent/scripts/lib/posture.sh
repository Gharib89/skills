# The owner's posture, sourced after `_lib.sh` by the scripts that judge it: present, away or off hours, read from the
# posture file (`posture.json` beside the ledger, written only by `posture.sh`) and the
# clock against the fleet file's `work_week` and `work_hours`. The super agent never
# infers posture from chat; `status`, `watch` and `posture` all judge it here.

# The default work hours, one local range, when the fleet file has no `work_hours`.
# shellcheck disable=SC2034  # read by setup.sh
sa_work_hours_default='09:00-18:00'

# sa_work_hours <fleet>: the fleet file's `work_hours` ("HH:MM-HH:MM", start before
# end, the default when it has none) as {start, end} in minutes after local midnight,
# or a refusal naming the file.
sa_work_hours() {
  jq -ec --arg d "$sa_work_hours_default" '(.work_hours // $d)
    | select(type == "string" and test("^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$"))
    | [scan("[0-9]{2}") | tonumber] | {start: (.[0] * 60 + .[1]), end: (.[2] * 60 + .[3])}
    | select(.start < .end)' "$1" 2>/dev/null \
    || sa_tooling "$1: not JSON, or work_hours is not one local range HH:MM-HH:MM with its start before its end"
}

# jq definitions over epoch seconds in local time (the TZ the scripts run in). `$week`
# is the work week's weekday numbers (0 is Sunday), `$h` the work hours {start, end}.
# `posture($p; $now; $week; $h)` reads the posture file `$p`:
#   {kind, since, until, quiet, publish, last}
# - `kind` `present`, `away` (typed, until its `until`) or `off-hours` (the clock).
#   `back` typed in off hours keeps the owner present until work hours next end.
# - `since` when the posture began (the away's start, or the work end that opened
#   this off-hours stretch); null while present.
# - `quiet` true when no need is alerted: off hours, and an away carried into them
#   from before this stretch began. `away` typed in off hours opts the stretch in.
# - `publish` the T3 Connect publishing the posture wants, `on` or `off`, null where
#   it keeps what was set (`back` typed in off hours).
# - `last` {since, ended} the stretch that ended most recently, which the return
#   digest reports: a `back`, or the off-hours stretch that ended at the last work start.
# shellcheck disable=SC2034  # read by status.sh, watch.sh and posture.sh
sa_jq_posture='
  def p_midnight: localtime as $t | . - ($t[3] * 3600 + $t[4] * 60 + ($t[5] | floor));
  # local midnight $d days from this one, by way of noon so a DST day lands right
  def p_day($d): (p_midnight + $d * 86400 + 43200) | p_midnight;
  def p_workday($week): localtime[6] as $w | $week | index($w) != null;
  def p_minutes: localtime | .[3] * 60 + .[4];
  def p_in_work($week; $h): p_workday($week) and (p_minutes as $m | $m >= $h.start and $m < $h.end);
  # the first work start or end after this time, or the last at or before it
  def p_next($week; $mins): . as $t | first(range(0; 9) | . as $d | $t | p_day($d)
    | select(p_workday($week)) | . + $mins * 60 | select(. > $t));
  def p_prev($week; $mins): . as $t | first(range(0; 9) | . as $d | $t | p_day(0 - $d)
    | select(p_workday($week)) | . + $mins * 60 | select(. <= $t));
  def posture($p; $now; $week; $h):
    ($now | p_in_work($week; $h)) as $work
    | (if $work then null else $now | p_prev($week; $h.end) end) as $stretch
    | ($p.away // null) as $a | ($p.back // null) as $b
    | (if ($p.present_until // 0) > $now then
         {kind: "present", since: null, until: $p.present_until, quiet: false, publish: (if $work then "on" else null end)}
       elif $a != null and $a.until > $now then
         (($work | not) and $a.since < $stretch) as $q
         | {kind: "away", since: $a.since, until: $a.until, quiet: $q, publish: (if $q then "off" else "on" end)}
       elif $work then {kind: "present", since: null, until: null, quiet: false, publish: "on"}
       else {kind: "off-hours", since: $stretch, until: ($now | p_next($week; $h.start)), quiet: true, publish: "off"} end)
    + ((if $work then $now | p_prev($week; $h.start) else null end) as $ws
      | (if $ws == null then null else ($ws - 1) | p_prev($week; $h.end) end) as $pe
      | {last: (if $b != null and $b.since != null and ($ws == null or $b.at >= $pe) then {since: $b.since, ended: $b.at}
          elif $ws != null then {since: ([$pe] + (if $a != null and $a.until >= $pe and $a.since < $pe then [$a.since] else [] end) | min), ended: $ws}
          else null end)});
  # HH:MM local, the form every posture text prints a time in
  def p_clock: strflocaltime("%H:%M");
'

# sa_posture_file <ledger>: the posture file beside the ledger.
sa_posture_file() { printf '%s/posture.json\n' "$(dirname "$1")"; }

# sa_posture <ledger> [<fleet>]: the posture now (`posture`'s object), the work week
# and hours from the fleet file when given and present, else Mon to Fri 09:00-18:00.
# A posture file that is no JSON object is refused by name.
sa_posture() {
  local f week='[1,2,3,4,5]' hours p
  f=$(sa_posture_file "$1")
  hours=$(jq -cn --arg d "$sa_work_hours_default" '$d | [scan("[0-9]{2}") | tonumber] | {start: (.[0] * 60 + .[1]), end: (.[2] * 60 + .[3])}')
  if [ -n "${2:-}" ] && [ -f "$2" ]; then
    week=$(sa_work_week "$2") || { printf '%s\n' "$week"; return 2; }
    hours=$(sa_work_hours "$2") || { printf '%s\n' "$hours"; return 2; }
  fi
  p='{}'
  if [ -e "$f" ]; then
    p=$(jq -ce 'select(type == "object")' "$f" 2>/dev/null) || sa_tooling "$f: not a posture file (a JSON object)"
  fi
  jq -cn --argjson p "$p" --argjson now "$(sa_now_s)" --argjson week "$week" --argjson h "$hours" \
    "$sa_jq_posture"'posture($p; $now; $week; $h)'
}
