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
# The same switch is mirrored to each linked machine (a fleet machine with an environment id and
# an `ssh` string; a check-only machine is never touched), whose T3 publishes on its own switch:
# `t3 connect publish [--disable] && t3 connect status` over that string, the one write the super
# agent sends over SSH (ADR 0023), and the only command it sends. A machine whose recorded state
# (`remote_published`) is already the wanted one is skipped; one that fails keeps its last state,
# so the next tick retries it, and it raises no need and leaves the exit code alone. A posture file
# with no `remote_published` has recorded no machine, so the next switch runs on every linked
# machine once, which is idempotent.
#
# `away` also starts a need thread for each open blocking need, and `back` closes
# them (need-thread.sh), last, once the posture file's lock is let go.
#
# stdout: {posture, publish, remote, need_threads}: `remote` an array of {machine, wanted, ok,
#         status} (a failure adds `exit`, the ssh exit) for each linked machine switched this call,
#         null when none was; `posture` the object `sa_posture`
#         (lib/posture.sh) answers after the command, `publish` the switch result
#         {wanted, ok, status} (a failure adds `exit`; `status` is the status line or
#         null) or null when no switch ran, `need_threads` need-thread.sh's answer to
#         `away` or `back`, {error} when it failed (nothing retries it: run `away`
#         again), or null for `show` and `tick`
# stderr: on exit 1, one line naming the switch, the t3 exit and the status line
#         it read (or none)
# exit: 0 done · 1 the publishing switch failed (the posture file is still written)
#       · 2 usage, an unreadable fleet file, a posture file of the wrong shape
#       (`sa_posture_read`), or a posture file lock it cannot take
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$(dirname "${BASH_SOURCE[0]}")/lib/posture.sh" || sa_tooling "cannot source lib/posture.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/ssh.sh" || sa_tooling "cannot source lib/ssh.sh"

usage='usage: posture [--ledger <file>] [--fleet <file>] (away [until HH:MM] | back | show | tick)'
sa_help "$usage" "$@"
ledger=$sa_default_ledger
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
wh=$(sa_week_hours "$fleet") || { printf '%s\n' "$wh"; exit 2; }
week=$(jq -c .week <<<"$wh") hours=$(jq -c .hours <<<"$wh")
file=$(sa_posture_file "$ledger") now=$(sa_now_s)
# one writer at a time: a `tick` and an owner's `away` each rewrite the file they read
[ "$cmd" = show ] || sa_lock "$file"
pre=$(sa_posture "$ledger" "$fleet") || { printf '%s\n' "$pre"; exit 2; }
doc=$(sa_posture_read "$file") || { printf '%s\n' "$doc"; exit 2; }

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
  line=null exit_code=0 ok=false found=''
  if [ "$want" = on ]; then t3 connect publish >/dev/null 2>&1 </dev/null || exit_code=$?
  else t3 connect publish --disable >/dev/null 2>&1 </dev/null || exit_code=$?; fi
  if [ "$exit_code" -eq 0 ]; then
    status=$(t3 connect status 2>/dev/null </dev/null) || status=''
    found=$(sa_publish_line "$status")
    [ -z "$found" ] || line=$(jq -Rn --arg l "$found" '$l')
    if sa_publish_done "$want" "$found"; then ok=true; fi
  fi
  if $ok; then
    doc=$(jq -c --arg w "$want" '.published = $w' <<<"$doc"); sa_write "$file" "$doc"
    publish=$(jq -cn --arg w "$want" --argjson l "$line" '{wanted: $w, ok: true, status: $l}')
  else
    publish=$(jq -cn --arg w "$want" --argjson l "$line" --argjson e "$exit_code" '{wanted: $w, ok: false, status: $l, exit: $e}')
    printf 'posture: switching publishing %s failed: t3 exit %s, status line %s\n' "$want" "$exit_code" "${found:-none}" >&2
    rc=1
  fi
fi
# The same switch, mirrored to each linked machine (a fleet machine with an environment id and an
# `ssh` string; a check-only machine is never touched), whose T3 publishes on its own switch. This is
# the one write this super agent sends over SSH (ADR 0023): the fixed command below, nothing else.
# A machine whose recorded state already is the wanted one is skipped; one that fails keeps its last
# state, so the next tick retries it, and it raises no need and does not change the exit code. The
# posture file's lock is let go for the calls (a hung machine must not hold a `tick` out of it), each
# bounded by `sa_bounded`, and taken again to record the machines that answered.
remote=[] done_m=()
if [ -n "$want" ]; then
  sa_unlock
  if [ "$want" = on ]; then rcmd='t3 connect publish && t3 connect status'; else rcmd='t3 connect publish --disable && t3 connect status'; fi
  while IFS=$'\t' read -r m target; do
    [ "$(jq -r --arg m "$m" '.remote_published[$m] // empty' <<<"$doc")" != "$want" ] || continue
    out='' rrc=1
    if sa_ssh_target_ok "$target"; then out=$(sa_bounded "${SA_REMOTE_TIMEOUT:-60}" ssh "${sa_ssh_opts[@]}" -o ServerAliveInterval=5 -o ServerAliveCountMax=2 "$target" "$rcmd" 2>/dev/null </dev/null) && rrc=0 || rrc=$?; fi
    found=$(sa_publish_line "$out") line=null
    [ -z "$found" ] || line=$(jq -Rn --arg l "$found" '$l')
    if [ "$rrc" -eq 0 ] && sa_publish_done "$want" "$found"; then
      done_m+=("$m")
      remote=$(jq -c --arg m "$m" --arg w "$want" --argjson l "$line" '. + [{machine: $m, wanted: $w, ok: true, status: $l}]' <<<"$remote")
    else
      remote=$(jq -c --arg m "$m" --arg w "$want" --argjson l "$line" --argjson e "$rrc" '. + [{machine: $m, wanted: $w, ok: false, status: $l, exit: $e}]' <<<"$remote")
    fi
  done < <(sa_linked_machines "$fleet")
  if [ "${#done_m[@]}" -gt 0 ]; then
    # another writer may have rewritten the file meanwhile: read it again, add only these machines
    sa_lock "$file"
    doc=$(sa_posture_read "$file") || { printf '%s\n' "$doc"; exit 2; }
    doc=$(jq -c --arg w "$want" '.remote_published += (reduce $ARGS.positional[] as $m ({}; .[$m] = $w))' --args "${done_m[@]}" <<<"$doc")
    sa_write "$file" "$doc"
  fi
fi
[ "$remote" != '[]' ] || remote=null
# `away` starts a need thread for each open blocking need, `back` closes them (need-thread.sh),
# after the posture file's lock is let go: a start's T3 calls outlast the 30 seconds a `tick` waits
sa_unlock
nt=null
case $cmd in away|back) nt=$(bash "$(dirname "${BASH_SOURCE[0]}")/need-thread.sh" --ledger "$ledger" --fleet "$fleet" "$cmd") \
  || { printf 'posture: need-thread %s failed\n' "$cmd" >&2
       nt=$(jq -cn --arg c "$cmd" --arg e "$(jq -r '.error? // empty' <<<"$nt" 2>/dev/null)" '{error: ("need-thread \($c) failed" + (if $e == "" then "" else ": \($e)" end))}'); } ;; esac
jq -cn --argjson p "$post" --argjson s "$publish" --argjson r "$remote" --argjson n "$nt" '{posture: $p, publish: $s, remote: $r, need_threads: $n}'
exit "$rc"
