#!/usr/bin/env bash
# The backstop turn in one call: is the watcher alive, and did anything change?
# It runs `reconcile` with the flags it is given (so the ledger is brought up to
# date, as on any wake, `--reads` included) and reads the watcher's lock, `<ledger>.watch`: the watcher
# is alive when the pid the lock holds is a live `watch.sh`.
#
#   pulse --ledger <file> [--fleet <file>] [--stall-window <s>] [--wait-window <s>] [--reads <dir>]
#         [--quota <file>] [--instance <id>]
#
# A backstop turn that finds `alive` true and `changed` false posts the text section
# and ends there: no transcript read, no further call. `changed` is true when the
# reconcile answer holds a changed row or an owed action (`changed` in _lib.sh): any
# of its lists but `entries`, `at_rest` and `ready` is not empty (a new list counts
# by default), an entry's stage moved, or its `status` holds a block to post or a
# need raised. A thread at rest that is only waiting for the owner's answer
# (`at_rest`) is not a change, nor is a waiting row that stays ready, nor an error of
# an entry that the ledger holds: its `escalate` row carries it until a need silences
# it, and an escalate row with a need is not in the answer. A dead watcher is
# `alive` false whatever else holds.
#
# stdout: one JSON line, then reconcile's text section, the whole chat message:
#         {alive, changed, end_turn, summary, skill}: `summary` is reconcile's JSON answer when
#         `changed`, null when not; `skill` is reconcile's `skill`, on every
#         answer: a stale copy alone is no change
# exit: 0 an answer · 2 usage, or reconcile's own exit 2 (its answer, not a pulse's,
#       is printed)
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }

usage='usage: pulse --ledger <file> [--fleet <file>] [--stall-window <s>] [--wait-window <s>] [--reads <dir>] [--quota <file>] [--instance <id>]'
sa_help "$usage" "$@"
ledger='' pass=()
while [ $# -gt 0 ]; do
  case $1 in
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2 ;;
    --fleet|--quota|--instance|--reads) sa_flag_value "$usage" "${2:-}" ;;
    --stall-window|--wait-window) sa_flag_value "$usage" "${2:-}"; sa_window_flag "$usage" "$2" ;;
    *) sa_tooling "$usage" ;;
  esac
  pass+=("$1" "$2"); shift 2
done
[ -n "$ledger" ] || sa_tooling "$usage"

summary=$(bash "$(dirname "${BASH_SOURCE[0]}")/reconcile.sh" "${pass[@]}"); rc=$?
if [ "$rc" -ne 0 ]; then printf '%s\n' "$summary"; exit "$rc"; fi
text=${summary#*$'\n'} summary=${summary%%$'\n'*}

pid=$(cat "$ledger.watch" 2>/dev/null)
alive=false
[ -n "$pid" ] && sa_pid_runs "$pid" '*watch.sh*' && alive=true

held=$(jq -c '(.entries // {}) | keys' "$ledger" 2>/dev/null) || held='[]'
jq -cn --argjson s "$summary" --argjson a "$alive" --argjson held "$held" "$sa_jq_norm$sa_jq_changed"'
  ($s | changed($held; true)) as $c
  | {alive: $a, changed: $c, end_turn: ($a and ($c | not)), summary: (if $c then $s else null end), skill: $s.skill}' || exit 2
printf '%s\n' "$text"
