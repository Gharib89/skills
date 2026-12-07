#!/usr/bin/env bash
# The owner's posture, typed: the only writer of the posture file (`posture.json`
# beside the ledger), and the one place the T3 Connect publishing switch is thrown.
# The super agent never infers posture from chat; it runs this when the owner types
# `away` or `back`, and the wake timer runs `tick` every 5 minutes.
#
#   posture [--ledger <file>] [--fleet <file>] (away [until HH:MM] | back | show | tick)
#
# `away` starts (or keeps, when already away) the stretch and ends it at HH:MM local,
# its next occurrence, else at the next start of work hours. `back` records its time
# and the stretch it ended; typed in off hours, it keeps the owner present until work
# hours next end. `show` writes nothing. `tick` throws the switch when the posture's
# publishing differs from what is recorded as published. The switch (also run by
# `away` when its posture wants a change) is `t3 connect publish --disable` (off) or
# `t3 connect publish` (on), then `t3 connect status`: it succeeds only when the
# command exited 0 and the status line `Publish agent activity:` says `enabled` (on)
# or `disabled` (off). Only then is `published` recorded, so a failure is retried by
# the next tick. Defaults: the ledger is `super-agent/ledger.json` under
# $XDG_STATE_HOME, the fleet file `super-agent/fleet.json` under $XDG_CONFIG_HOME.
#
# stdout: {posture, publish}: `posture` the object `sa_posture` (lib/posture.sh)
#         answers after the command, `publish` the switch result {wanted, ok,
#         status} (a failure adds `exit`; `status` is the status line or null) or
#         null when no switch ran
# exit: 0 done · 1 the publishing switch failed (the posture file is still written)
#       · 2 usage, an unreadable fleet or posture file
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$(dirname "${BASH_SOURCE[0]}")/lib/posture.sh" || sa_tooling "cannot source lib/posture.sh"

usage='usage: posture [--ledger <file>] [--fleet <file>] (away [until HH:MM] | back | show | tick)'
sa_help "$usage" "$@"
ledger=${XDG_STATE_HOME:-$HOME/.local/state}/super-agent/ledger.json
fleet=$sa_default_fleet
words=()
while [ $# -gt 0 ]; do
  case $1 in
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2; shift 2 ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2; shift 2 ;;
    -*) sa_tooling "$usage" ;;
    *) words+=("$1"); shift ;;
  esac
done
set -- "${words[@]:-}"
cmd=${1:-} at_time=''
case $cmd in
  away) case ${2:-} in
      '') ;;
      until) case ${3:-} in [01][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]) at_time=$3 ;; *) sa_tooling "$usage" ;; esac
        [ $# -eq 3 ] || sa_tooling "$usage" ;;
      *) sa_tooling "$usage" ;;
    esac ;;
  back|show|tick) [ $# -eq 1 ] || sa_tooling "$usage" ;;
  *) sa_tooling "$usage" ;;
esac

# the same week and hours sa_posture judges by
week='[1,2,3,4,5]' hours=$(jq -cn --arg d "$sa_work_hours_default" '$d | [scan("[0-9]{2}") | tonumber] | {start: (.[0] * 60 + .[1]), end: (.[2] * 60 + .[3])}')
if [ -f "$fleet" ]; then
  week=$(sa_work_week "$fleet") || { printf '%s\n' "$week"; exit 2; }
  hours=$(sa_work_hours "$fleet") || { printf '%s\n' "$hours"; exit 2; }
fi
file=$(sa_posture_file "$ledger") now=$(sa_now_s)
# one writer at a time: a `tick` and an owner's `away` each rewrite the file they read
[ "$cmd" = show ] || sa_lock "$file"
pre=$(sa_posture "$ledger" "$fleet") || { printf '%s\n' "$pre"; exit 2; }
doc='{}'
[ ! -e "$file" ] || doc=$(jq -ce 'select(type == "object")' "$file" 2>/dev/null) || sa_tooling "$file: not a posture file (a JSON object)"

case $cmd in
  away)
    mins=$(jq -nr --arg u "$at_time" '($u | if . == "" then null else split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber) end)')
    doc=$(jq -c --argjson pre "$pre" --argjson now "$now" --argjson week "$week" --argjson h "$hours" --argjson m "${mins:-null}" \
      "$sa_jq_posture"'
      (if $pre.kind == "away" then $pre.since else $now end) as $since
      | (if $m == null then $now | p_next($week; $h.start)
         else $now as $t | first(range(0; 3) | . as $d | $t | p_day($d) + $m * 60 | select(. > $t)) end) as $end
      | del(.present_until, .back) | .away = {since: $since, until: $end}' <<<"$doc") ;;
  back)
    doc=$(jq -c --argjson pre "$pre" --argjson now "$now" --argjson week "$week" --argjson h "$hours" \
      "$sa_jq_posture"'
      del(.away) | .back = {at: $now, since: $pre.since}
      | if ($now | p_in_work($week; $h)) then del(.present_until) else .present_until = ($now | p_next($week; $h.end)) end' <<<"$doc") ;;
esac
case $cmd in away|back) sa_write "$file" "$doc" ;; esac

post=$(sa_posture "$ledger" "$fleet") || { printf '%s\n' "$post"; exit 2; }
publish=null rc=0
want=$(jq -r '.publish // empty' <<<"$post")
case $cmd in back|show) want='' ;; esac
if [ -n "$want" ] && [ "$want" != "$(jq -r '.published // empty' <<<"$doc")" ]; then
  # the switch: the command, then T3's own word for what it now publishes
  line=null exit_code=0 ok=false
  if [ "$want" = on ]; then t3 connect publish >/dev/null 2>&1 </dev/null || exit_code=$?
  else t3 connect publish --disable >/dev/null 2>&1 </dev/null || exit_code=$?; fi
  if [ "$exit_code" -eq 0 ]; then
    status=$(t3 connect status 2>/dev/null </dev/null) || status=''
    # the real status indents its lines; `found` is the line with its indent cut
    found=$(sed -n '/^[[:space:]]*Publish agent activity:/{s/^[[:space:]]*//;p;q;}' <<<"$status")
    [ -z "$found" ] || line=$(jq -Rn --arg l "$found" '$l')
    case "$want:${found##*: }" in on:enabled|off:disabled) ok=true ;; esac
  fi
  if $ok; then
    sa_write "$file" "$(jq -c --arg w "$want" '.published = $w' <<<"$doc")"
    publish=$(jq -cn --arg w "$want" --argjson l "$line" '{wanted: $w, ok: true, status: $l}')
  else
    publish=$(jq -cn --arg w "$want" --argjson l "$line" --argjson e "$exit_code" '{wanted: $w, ok: false, status: $l, exit: $e}')
    rc=1
  fi
fi
jq -cn --argjson p "$post" --argjson s "$publish" '{posture: $p, publish: $s}'
exit "$rc"
