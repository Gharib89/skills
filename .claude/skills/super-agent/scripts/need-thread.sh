#!/usr/bin/env bash
# The need threads of blocking needs (lib/need-thread.sh says what one is): a blocking need
# that reaches the owner's phone as its own small thread while the posture is away, because a
# phone shows only a title and `Input`, `Approval` or `Done`. `status` raises one in-process as
# it marks a need alerted or reminded; `posture away` and `back` run `away` and `back`; `watch`
# and `reconcile` run `poll`.
#
#   need-thread --ledger <file> [--fleet <file>] (raise <key> [--reminder] | away | back | poll)
#
# `raise` starts the thread for one need if it should have one: the posture is away (not carried
# into off hours), the need is open, blocking, has options (not `--answer-in`) and no answer, its
# own entry's thread has no pending request, and it has no current thread (with `--reminder`, the
# current one is closed first, its closing `why` `reminder`). `away` raises each open blocking need that has none.
# `back` closes every current thread. A failed start runs the fallback; when both fail the need
# is marked `retry`; a start that exited 0 or timed out naming no thread is marked `unknown`.
# `poll` first starts again each need marked `retry`, runs the fallback for each `unknown` one
# past the wait below, then reads each current thread and each closing one:
# a start that has not reached its pending request in the fleet file's `need_thread.wait` seconds
# (default 300) is replaced by the notify-only fallback; an `Answer: <n>` in range is recorded on
# the need and as a ruling, one out of range is refused, `Answer: other` returns the owner's words;
# an answer in a thread the reminder, the fallback or `back` closed is recorded when the need is
# open and unanswered, any other late answer is dropped once; a current thread the CLI says is no
# longer available is let go; a closing thread that is deleted, archived, or settled with nothing
# pending leaves. The commands are the fleet file's `need_thread` {command, fallback, wait}, run by
# `bash -c` with the message on stdin and $SA_NEED_TITLE and $SA_NEED_PROJECT set. --fleet
# defaults to `super-agent/fleet.json` under $XDG_CONFIG_HOME. Each event is a line of
# `need-threads.jsonl` beside the ledger: started, fallback, failed, unknown (a start that exited 0
# or timed out naming no thread), asked, answered, refused, late, gone and settled.
#
# stdout: `raise` {key, started, thread, via} (via ask or notify, null when none started) ·
#         `away` {started: [the `raise` object of each thread started]} · `back` {closed: [keys]} ·
#         `poll` {new, owed}: `new` the lines to tell (an answer recorded, an answer refused, a late
#         answer dropped), `owed` {key, thread, reason, detail} rows, reason `need-answered` for
#         each need holding an answer and `need-thread-cleanup` for each thread still closing
# exit: 0 done · 2 usage, an unreadable ledger, posture or fleet file, or a lock it cannot take
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$(dirname "${BASH_SOURCE[0]}")/lib/need-thread.sh" || sa_tooling "cannot source lib/need-thread.sh"
source "$(dirname "${BASH_SOURCE[0]}")/need-thread.d/poll.sh" || sa_tooling "cannot source need-thread.d/poll.sh"

usage='usage: need-thread --ledger <file> [--fleet <file>] (raise <key> [--reminder] | away | back | poll)'
sa_help "$usage" "$@"
ledger='' fleet=$sa_default_fleet words=()
while [ $# -gt 0 ]; do
  case $1 in
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2; shift 2 ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2; shift 2 ;;
    --reminder) words+=("$1"); shift ;;
    -*) sa_tooling "$usage" ;;
    *) words+=("$1"); shift ;;
  esac
done
[ -n "$ledger" ] || sa_tooling "$usage"
set -- ${words[@]+"${words[@]}"}
case ${1:-} in
  raise) { [ $# -eq 2 ] || { [ $# -eq 3 ] && [ "$3" = --reminder ]; }; } || sa_tooling "$usage"
    case $2 in --*) sa_tooling "$usage" ;; esac
    nt_raise "$2" "$([ "${3:-}" = --reminder ] && echo true || echo false)"
    printf '%s\n' "$nt_result" ;;
  away) [ $# -eq 1 ] || sa_tooling "$usage"
    nt_away
    jq -cn --argjson s "$nt_started" '{started: $s}' ;;
  back) [ $# -eq 1 ] || sa_tooling "$usage"
    nt_back
    jq -cn --argjson c "$nt_closed" '{closed: $c}' ;;
  poll) [ $# -eq 1 ] || sa_tooling "$usage"
    nt_poll
    printf '%s\n' "$nt_result" ;;
  *) sa_tooling "$usage" ;;
esac
