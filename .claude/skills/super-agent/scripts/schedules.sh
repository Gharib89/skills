#!/usr/bin/env bash
# Propose the recurring schedules, one JSON answer: a morning ledger report, the
# hourly backstop and a weekly retro-run per active repo. It only proposes,
# creates nothing and reads nothing off GitHub or T3; the super agent makes the
# morning report and each retro-run with `schedule_task` after the owner's yes,
# and the backstop without asking.
#
#   schedules --fleet <file> [--ledger <file>] [--morning <HH:MM>] [--retro-day <0-6>]
#
# The morning report runs in the super agent's own thread at `--morning`
# (default the start of the fleet file's `work_hours`, 09:00 when it has none)
# on the fleet file's `work_week` (weekday numbers, 0 is Sunday, in week order;
# default Monday to Friday). Every fire first counts the
# scorecard rows still missing (`scorecard.sh row`, whether or not a handover
# follows), then runs the weekly review step (`scorecard.sh review --once`, which
# acts once a week), then hands over to a fresh super-agent thread only when
# `handover.sh --due` says the loaded skill copy is stale; each
# retro-run runs weekly
# on `--retro-day` (default the work week's last day) at 09:00 in that repo's
# own T3 project. The prompts
# carry no path or host: the thread already knows its ledger.
#
# The backstop is the wake that runs the wake command (`wake.sh`) while a watcher lives, for a
# stale skill copy; a watcher that died is the wake
# timer's (`wake-timer.sh`). It is `enabled` only while the `--ledger` holds an open
# entry on a linked machine (one with an `environment_id`): with none, the wake timer
# covers the local case with no model turn, so the super agent deletes it. Hourly,
# since a faster one found nothing to do and cost context on each wake. It
# belongs to the loop, not the owner's choices, so no yes is asked for it.
# Its trigger shape, {type: "interval", everyMs} with everyMs at least 60000, is
# the one the T3 `schedule_task` tool's own schema declares (read 2026-11-18).
#
# stdout: {morning: {...}, backstop: {...same fields, enabled}, retro: [{repo, title,
#         bind, schedule, prompt}]}: `bind` `this-thread` or `repo-project`,
#         `enabled` false with no --ledger or no such file,
#         `schedule` the `schedule_task` trigger object; `retro` is empty when
#         the fleet file has no active repos
# exit: 0 a proposal · 2 usage, an unreadable --ledger, or a fleet file that is unreadable or whose
#       `work_week` is not a non-empty list of distinct days 0 to 6, or (with no
#       --morning) whose `work_hours` is not one local range HH:MM-HH:MM
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$(dirname "${BASH_SOURCE[0]}")/lib/posture.sh" || sa_tooling "cannot source lib/posture.sh"

usage='usage: schedules --fleet <file> [--ledger <file>] [--morning <HH:MM>] [--retro-day <0-6>]'
sa_help "$usage" "$@"
fleet='' ledger='' morning='' day=''
while [ $# -gt 0 ]; do
  case $1 in
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2 ;;
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2 ;;
    --morning) sa_flag_value "$usage" "${2:-}"; case $2 in [01][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]) morning=$2 ;; *) sa_tooling "$usage" ;; esac ;;
    --retro-day) sa_flag_value "$usage" "${2:-}"; case $2 in [0-6]) day=$2 ;; *) sa_tooling "$usage" ;; esac ;;
    *) sa_tooling "$usage" ;;
  esac
  shift 2
done
[ -n "$fleet" ] || sa_tooling "$usage"
[ -f "$fleet" ] || sa_tooling "$fleet: no such file, run setup"
jq -e '((.active_repos // []) | type) == "array"' "$fleet" >/dev/null 2>&1 || sa_tooling "$fleet: not a fleet file (active_repos must be an array)"

week=$(sa_work_week "$fleet") || { printf '%s\n' "$week"; exit 2; }
if [ -z "$morning" ]; then
  hours=$(sa_work_hours "$fleet") || { printf '%s\n' "$hours"; exit 2; }
  morning=$(jq -r '"\(.start / 60 | floor | tostring | "0" + . | .[-2:]):\(.start % 60 | tostring | "0" + . | .[-2:])"' <<<"$hours")
fi
linked=false
if [ -n "$ledger" ]; then
  sa_read "$ledger"
  linked=$(jq "$sa_jq_open"'any(.entries[]; is_open and .environment_id != null)' <<<"$doc")
fi

jq -cn --slurpfile f "$fleet" --argjson week "$week" --arg m "$morning" --arg d "$day" --argjson linked "$linked" '
  (if $d == "" then $week[-1] else ($d | tonumber) end) as $d
  | {morning: {title: "Super agent morning report", bind: "this-thread",
     schedule: {type: "fixed_time", timeOfDay: $m, weekdays: $week},
     prompt: "Morning report: first count the missing scorecard rows, scripts/scorecard.sh row --ledger <ledger> (a failure is said in chat, never a hold), then run the weekly review step, scripts/scorecard.sh review --once --ledger <ledger>, which once a week records each finding of the last full week (a missed target, an unused guard and the like) as a ledger need (a failure is said in chat, never a hold), then run scripts/handover.sh --due: when its `due` is true, hand over, the steps of SKILL.md Handover in order; otherwise hand over nothing. The thread that runs on then posts the status.sh --digest block as printed."},
   backstop: {title: "Super agent backstop", bind: "this-thread",
     schedule: {type: "interval", everyMs: 3600000}, enabled: $linked,
     prompt: "Backstop: run scripts/wake.sh and follow SKILL.md step 4"},
   retro: [($f[0].active_repos // [])[] | {repo: ., title: "Retro run \(.)", bind: "repo-project",
     schedule: {type: "fixed_time", timeOfDay: "09:00", weekdays: [$d]},
     prompt: "/retro-run"}]}'
