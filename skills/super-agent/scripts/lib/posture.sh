# The owner's posture, sourced after `_lib.sh` by the scripts that judge it: present, away or off hours, read from the
# posture file (`posture.json` beside the ledger, written only by `posture.sh`) and the
# clock against the fleet file's `work_week` and `work_hours`. The super agent never
# infers posture from chat; `status`, `watch`, `posture`, `setup` and the scorecard all
# judge it here. It also holds `wake_text`, the rule reconcile and wake share for a
# wake's chat message, since the away line is part of it.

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

# sa_week_hours [<fleet>]: {week, hours}, the fleet file's work week (`sa_work_week`)
# and work hours (`sa_work_hours`), Mon to Fri and the default hours when no file is
# given or it is absent. A bad file prints its refusal and returns 2.
sa_week_hours() {
  local week='[1,2,3,4,5]' hours
  if [ -n "${1:-}" ] && [ -f "$1" ]; then
    week=$(sa_work_week "$1") || { printf '%s\n' "$week"; return 2; }
    hours=$(sa_work_hours "$1") || { printf '%s\n' "$hours"; return 2; }
  else
    hours=$(sa_work_hours <(printf '{}\n'))
  fi
  jq -cn --argjson w "$week" --argjson h "$hours" '{week: $w, hours: $h}'
}

# The ledger `posture` defaults to, and the one setup reads the posture beside.
# shellcheck disable=SC2034  # read by posture.sh and setup.d/publish.sh
sa_default_ledger=${XDG_STATE_HOME:-$HOME/.local/state}/super-agent/ledger.json

# sa_publish_done <wanted on|off> <status line>: true when T3's own word for what it publishes is
# the wanted one (`enabled` for on, `disabled` for off).
sa_publish_done() { case "$1:${2##*: }" in on:enabled|off:disabled) return 0 ;; *) return 1 ;; esac; }

# sa_publish_line <t3 connect status output>: its `Publish agent activity:` line with
# the indent the real status puts before it cut, or nothing when it has none.
sa_publish_line() { sed -n '/^[[:space:]]*Publish agent activity:/{s/^[[:space:]]*//;p;q;}' <<<"$1"; }

# jq: `wake_text` on a status answer is the chat message for a wake: the away line while
# the owner is away or off (status prints no block then), else the changed block, else
# the no-change line, else `Status failed: <error>`.
# shellcheck disable=SC2034  # read by reconcile.d/answer.sh and wake.sh
sa_jq_wake_text='def wake_text: if (.away // null) != null then .away elif (.block // "") != "" then .block
  elif .no_change != null then .no_change else "Status failed: \(.error // "no answer")" end;'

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

# sa_posture_read <file>: the posture file's object, {} when it is absent. A file
# that is no JSON object, or a field of the wrong shape, prints a refusal naming the
# file and the field and returns 2. The shapes: `away` {since, until} and `back`
# {at, since} (since null when typed while present) in epoch seconds, `present_until`
# a number, `published` `on` or `off`, `remote_published` {<machine>: `on` or `off`}; each may be absent.
sa_posture_read() {
  local bad
  [ -e "$1" ] || { printf '{}\n'; return 0; }
  # slurped, so an empty file or two objects in one is refused too
  bad=$(jq -rs 'def num: type == "number";
    if length != 1 or (.[0] | type) != "object" then "not a posture file (a JSON object)" else .[0] |
    [(select(has("away") and ((.away | type == "object" and (.since | num) and (.until | num)) | not))
        | "away is not {since, until} in epoch seconds"),
     (select(has("back") and ((.back | type == "object" and (.at | num) and (.since | num or . == null)) | not))
        | "back is not {at, since} in epoch seconds, since a number or null"),
     (select(has("present_until") and (.present_until | num | not)) | "present_until is not epoch seconds"),
     (select(has("published") and (.published | IN("on", "off") | not)) | "published is not on or off"),
     (select(has("remote_published") and ((.remote_published | type == "object" and all(.[]; IN("on", "off"))) | not))
        | "remote_published is not an object of on or off")]
    | first // empty end' "$1" 2>/dev/null) || bad='not a posture file (a JSON object)'
  [ -z "$bad" ] || (sa_tooling "$1: $bad") || return 2
  jq -c . "$1"
}

# sa_posture <ledger> [<fleet>]: the posture now (`posture`'s object), the work week
# and hours from `sa_week_hours`. A bad fleet or posture file prints its refusal and
# returns 2.
sa_posture() {
  local wh p
  wh=$(sa_week_hours "${2:-}") || { printf '%s\n' "$wh"; return 2; }
  p=$(sa_posture_read "$(sa_posture_file "$1")") || { printf '%s\n' "$p"; return 2; }
  jq -cn --argjson p "$p" --argjson now "$(sa_now_s)" --argjson wh "$wh" \
    "$sa_jq_posture"'posture($p; $now; $wh.week; $wh.hours)'
}
