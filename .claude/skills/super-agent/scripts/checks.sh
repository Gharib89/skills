#!/usr/bin/env bash
# Run the due recurring checks: one pass, made by the wake timer last on each of its
# ticks, with no model and no thread. A recurring check (`ledger check`) is a
# read-only command on the allow-list (lib/checks.sh) run every `every` minutes,
# with no shell, under a 60 second timeout, its stdin closed; a `machine-check`
# command runs through machine-check.sh with the fleet file, under the same
# timeout, its `ok` output the check's output and any other result a failed
# command.
#
#   checks [--ledger <file>] [--fleet <file>]
#
# A check is due when it never ran or its last run is `every` minutes old, less a
# minute for the timer's jitter. A due check fires, sending the super agent's own
# thread (`own_thread`) one line, `Recurring check: check:<slug> <reasons>`, the
# reasons joined by `; `, when:
#   changed                     its output's hash differs from the last run's (`--changed`;
#                               a first run only records the hash)
#   crossed above|below <v>: <n> the first whole-word number in its output (a `%` after
#                               it allowed) crossed the threshold since the last run (a
#                               first run over it counts)
#   failed: <why>               the command failed (`exit <n>`, machine-check's result,
#                               `no answer`), or printed no number for a threshold, where
#                               the last run did not fail
#   missed a run: <age>         its last run is two intervals old or more
# The line carries no output or stderr text, which a third party may write: only
# the number a threshold read.
# Nothing else wakes the thread: an unchanged result, a threshold still crossed, a
# command still failing. A failed run keeps the last good hash, so a recovery to the
# same output wakes nothing. A `--once` check ends on its first changed or crossed
# fire; any check is removed, unrun, once its `expires` has passed.
#
# Each step is a JSON line in `checks.jsonl` beside the ledger, which the scorecard
# reads: `{at, event: "fire", key, reasons, sent}` (`sent` false when the send failed
# or no own thread is recorded), `{at, event: "missed", key, minutes}` and `{at,
# event: "ended", key, why: "first-fire" | "expired"}`. Defaults: the ledger is
# `super-agent/ledger.json` under $XDG_STATE_HOME, the fleet file
# `super-agent/fleet.json` under $XDG_CONFIG_HOME.
#
# contract: bare-run
# stdout: {ran: [key], fired: [{key, line, sent}], ended: [{key, why}]}
# exit: 0 a pass, whatever the checks found · 2 usage, an unreadable ledger, a check
#       of another shape than `ledger check` writes (named), or a write that failed
set -uo pipefail
here=$(dirname "${BASH_SOURCE[0]}")
source "$here/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }

usage='usage: checks [--ledger <file>] [--fleet <file>]'
sa_help "$usage" "$@"
ledger=${XDG_STATE_HOME:-$HOME/.local/state}/super-agent/ledger.json
fleet=$sa_default_fleet
while [ $# -gt 0 ]; do
  case $1 in
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2 ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2 ;;
    *) sa_tooling "$usage" ;;
  esac
  shift 2
done
sa_read "$ledger"
answer='{"ran":[],"fired":[],"ended":[]}'
[ "$(jq '(.checks // {}) | length' <<<"$doc")" -gt 0 ] || { printf '%s\n' "$answer"; exit 0; }
# The ledger is hand-editable: a check this pass cannot run stops it, by name.
# The first field of the first check that fails its test, by name.
bad=$(jq -r 'def need($ok; $f): if $ok then empty else $f end;
  first((.checks // {}) | to_entries[] | .key as $k | .value | [
    need(.every | type == "number" and . >= 5 and . == floor; "every"),
    need(.command | type == "array" and length > 0 and all(type == "string"); "command"),
    need(.condition.kind == "changed" or ((.condition.kind | IN("above", "below")) and (.condition.value | type == "number")); "condition"),
    need(.ends | IN("first-fire", "uncheck"); "ends"),
    need(.created_at | type == "string"; "created_at"),
    need(.expires | type == "string" and (try fromdate catch null) != null; "expires"),
    need(.last_run | . == null or type == "number"; "last_run"),
    need(.hash | . == null or type == "string"; "hash"),
    need((.crossed | type == "boolean") and (.failed | type == "boolean"); "crossed or failed")
  ] | select(length > 0) | "\($k)\t\(.[0])")' <<<"$doc" 2>/dev/null) || sa_tooling "cannot read the checks in $ledger"
[ -z "$bad" ] || sa_tooling "${bad%%$'\t'*} in $ledger is malformed: ${bad#*$'\t'}"
now=$(sa_now_s) own=$(jq -r '.own_thread // empty' <<<"$doc")
at=$(jq -rn --argjson s "$now" '$s | todate')
log=$(dirname "$ledger")/checks.jsonl
log_failed=''
event() { jq -cn --arg at "$at" --arg e "$1" --argjson f "$2" '{at: $at, event: $e} + $f' >> "$log" || log_failed=1; }
add() { answer=$(jq -c --arg f "$1" --argjson v "$2" '.[$f] += [$v]' <<<"$answer"); }
end_check() { local f; f=$(jq -cn --arg k "$1" --arg w "$2" '{key: $k, why: $w}'); event ended "$f"; add ended "$f"; }
updates='{}'

while IFS= read -r c; do
  key=$(jq -r .key <<<"$c")
  if [ "$(jq --argjson n "$now" '(.expires | fromdate) <= $n' <<<"$c")" = true ]; then end_check "$key" expired; continue; fi
  every=$(($(jq -r .every <<<"$c") * 60)) last=$(jq -r '.last_run // empty' <<<"$c")
  [ -z "$last" ] || [ $((now - last)) -ge $((every - 60)) ] || continue
  add ran "$(jq -cn --arg k "$key" '$k')"
  reasons=()
  if [ -n "$last" ] && [ $((now - last)) -ge $((2 * every)) ]; then
    reasons+=("missed a run: last ran $(((now - last) / 60)) minutes ago")
    event missed "$(jq -cn --arg k "$key" --argjson m $(((now - last) / 60)) '{key: $k, minutes: $m}')"
  fi
  argv=()
  while IFS= read -r -d '' w; do argv+=("$w"); done < <(jq -j '.command[] | tostring + "\u0000"' <<<"$c")
  out='' err='' rc=0
  if ! sa_check_cmd_ok "${argv[@]}"; then rc=1 err="not on the read-only allow-list"
  elif [ "${argv[0]}" = machine-check ]; then
    res=$(timeout 60 bash "$here/machine-check.sh" --fleet "$fleet" "${argv[@]:1}" 2>/dev/null </dev/null)
    result=$(jq -r '.result // empty' <<<"$res" 2>/dev/null)
    if [ "$result" = ok ]; then out=$(jq -r '.output // ""' <<<"$res")
    else rc=1 err=${result:-no answer}; fi
  else
    out=$(timeout 60 "${argv[@]}" 2>/dev/null </dev/null) || { rc=$?; err="exit $rc"; }
  fi
  cond=$(jq -r .condition.kind <<<"$c") v=$(jq -r '.condition.value // empty' <<<"$c")
  hash=$(jq -r '.hash // empty' <<<"$c") crossed=$(jq -r .crossed <<<"$c") failed=false
  was_failed=$(jq -r .failed <<<"$c") hit=false
  if [ "$rc" = 0 ] && [ "$cond" != changed ]; then
    num=$(tr -s ' \t' '\n' <<<"$out" | grep -m1 -xE -- '-?[0-9]+(\.[0-9]+)?%?' | tr -d %)
    [ -n "$num" ] || { rc=1 err="no number in its output"; }
  fi
  if [ "$rc" != 0 ]; then
    failed=true
    [ "$was_failed" = true ] || reasons+=("failed: $err")
  elif [ "$cond" = changed ]; then
    new=$(printf '%s' "$out" | sha256sum | cut -d' ' -f1)
    if [ -n "$hash" ] && [ "$new" != "$hash" ]; then reasons+=(changed); hit=true; fi
    hash=$new
  else
    now_crossed=$(jq -n --arg n "$num" --argjson v "$v" --arg c "$cond" '($n | tonumber) as $n | if $c == "above" then $n > $v else $n < $v end')
    if [ "$now_crossed" = true ] && [ "$crossed" != true ]; then reasons+=("crossed $cond $v: $num"); hit=true; fi
    crossed=$now_crossed
  fi
  updates=$(jq -c --arg k "$key" --argjson n "$now" --arg h "$hash" --argjson x "$crossed" --argjson f "$failed" --argjson c "$c" \
    '.[$k] = {created_at: $c.created_at, last_run: $n, hash: (if $h == "" then null else $h end), crossed: $x, failed: $f}' <<<"$updates")
  [ ${#reasons[@]} -gt 0 ] || continue
  line="Recurring check: $key $(printf '%s; ' "${reasons[@]}" | sed 's/; $//')"
  sent=false
  if [ -n "$own" ] && t3 thread send "$own" "$line" >/dev/null 2>&1 </dev/null; then sent=true; fi
  event fire "$(jq -cn --arg k "$key" --argjson s "$sent" --argjson r "$(sa_json_args "${reasons[@]}")" \
    '{key: $k, reasons: $r, sent: $s}')"
  add fired "$(jq -cn --arg k "$key" --arg l "$line" --argjson s "$sent" '{key: $k, line: $l, sent: $s}')"
  if [ "$hit" = true ] && [ "$(jq -r .ends <<<"$c")" = first-fire ]; then end_check "$key" first-fire; fi
done < <(jq -c '.checks[]' <<<"$doc")

# Under the lock, re-read: a check dropped, or replaced by a new `check` of its slug
# (another `created_at`), meanwhile is left as it is now.
sa_update "$ledger" '(.checks // {}) as $was | .checks = ($was
    | with_entries(select(.key as $k | (($gone | index($k)) == null) or $was[$k].created_at != $read[$k].created_at))
    | reduce ($u | to_entries[]) as $e (.; if .[$e.key].created_at == $e.value.created_at then .[$e.key] += $e.value else . end))' \
  --argjson gone "$(jq -c '[.ended[].key]' <<<"$answer")" --argjson u "$updates" --argjson read "$(jq -c '.checks' <<<"$doc")"
[ -z "$log_failed" ] || sa_tooling "cannot append to $log"
printf '%s\n' "$answer"
