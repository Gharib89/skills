#!/usr/bin/env bash
# Run the due recurring checks: one pass, made by the wake timer first on each of its
# ticks, with no model and no thread. A recurring check (`ledger check`) is a
# read-only command on the allow-list (lib/checks.sh) run every `every` minutes,
# with no shell, under a 60 second timeout, its stdin closed; a `machine-check`
# command runs through machine-check.sh with the fleet file, its `ok` output the
# check's output and any other result a failed command.
#
#   checks [--ledger <file>] [--fleet <file>]
#
# A check is due when it never ran or its last run is `every` minutes old, less a
# minute for the timer's jitter. A due check fires, sending the super agent's own
# thread (`own_thread`) one line, `Recurring check: check:<slug> <reasons>`, the
# reasons joined by `; `, when:
#   changed: <first line>       its output's hash differs from the last run's (`--changed`)
#   crossed above|below <v>: <n> the first number in its output crossed the threshold
#                               since the last run (a first run over it counts)
#   failed: <why>               the command failed, or printed no number for a
#                               threshold, where the last run did not fail
#   missed a run: <age>         its last run is two intervals old or more
# Nothing else wakes the thread: an unchanged result, a threshold still crossed, a
# command still failing. A failed run keeps the last good hash, so a recovery to the
# same output wakes nothing. A `--once` check ends on its first changed or crossed
# fire; a `--keep` one is removed, unrun, once its `expires` has passed.
#
# Each step is a JSON line in `checks.jsonl` beside the ledger, which the scorecard
# reads: `{at, event: "fire", key, reasons, sent}` (`sent` false when the send failed
# or no own thread is recorded), `{at, event: "missed", key, minutes}` and `{at,
# event: "ended", key, why: "first-fire" | "expired"}`. Defaults: the ledger is
# `super-agent/ledger.json` under $XDG_STATE_HOME, the fleet file
# `super-agent/fleet.json` under $XDG_CONFIG_HOME.
#
# stdout: {ran: [key], fired: [{key, line, sent}], ended: [{key, why}]}
# exit: 0 a pass, whatever the checks found · 2 usage, an unreadable ledger, or a
#       write that failed
set -uo pipefail
here=$(dirname "${BASH_SOURCE[0]}")
source "$here/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$here/lib/ssh.sh" || { printf '{"error":"cannot source lib/ssh.sh"}\n'; exit 2; }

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
now=$(sa_now_s) own=$(jq -r '.own_thread // empty' <<<"$doc")
at=$(jq -rn --argjson s "$now" '$s | todate')
log=$(dirname "$ledger")/checks.jsonl
errf=$(mktemp) || sa_tooling "mktemp failed"
trap 'rm -f "$errf"' EXIT
event() { jq -cn --arg at "$at" --arg e "$1" --argjson f "$2" '{at: $at, event: $e} + $f' >> "$log"; }
add() { answer=$(jq -c --arg f "$1" --argjson v "$2" '.[$f] += [$v]' <<<"$answer"); }
updates='{}'

while IFS= read -r c; do
  key=$(jq -r .key <<<"$c")
  if [ "$(jq --argjson n "$now" '.expires != null and (.expires | fromdate) <= $n' <<<"$c")" = true ]; then
    event ended "$(jq -cn --arg k "$key" '{key: $k, why: "expired"}')"; add ended "$(jq -cn --arg k "$key" '{key: $k, why: "expired"}')"
    continue
  fi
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
    res=$(bash "$here/machine-check.sh" --fleet "$fleet" "${argv[@]:1}" 2>/dev/null)
    if [ "$(jq -r '.result // empty' <<<"$res" 2>/dev/null)" = ok ]; then out=$(jq -r .output <<<"$res")
    else rc=1 err=$(jq -r '"\(.result // "failed"): \(.reason // .error // "no answer")"' <<<"$res" 2>/dev/null) || err="machine-check gave no answer"; fi
  else
    out=$(timeout 60 "${argv[@]}" 2>"$errf" </dev/null) || rc=$?
    err=$(sa_last_line "$(cat "$errf")")
    [ "$rc" = 0 ] || err="exit $rc${err:+: $err}"
  fi
  cond=$(jq -r .condition.kind <<<"$c") v=$(jq -r '.condition.value // empty' <<<"$c")
  hash=$(jq -r '.hash // empty' <<<"$c") crossed=$(jq -r .crossed <<<"$c") failed=false
  was_failed=$(jq -r .failed <<<"$c") hit=false
  if [ "$rc" = 0 ] && [ "$cond" != changed ]; then
    num=$(grep -oE -- '-?[0-9]+(\.[0-9]+)?' <<<"$out" | head -n1)
    [ -n "$num" ] || { rc=1 err="no number in its output"; }
  fi
  if [ "$rc" != 0 ]; then
    failed=true
    [ "$was_failed" = true ] || reasons+=("failed: $err")
  elif [ "$cond" = changed ]; then
    new=$(printf '%s' "$out" | sha256sum | cut -d' ' -f1)
    if [ -n "$hash" ] && [ "$new" != "$hash" ]; then reasons+=("changed: $(head -n1 <<<"$out")"); hit=true; fi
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
  event fire "$(jq -cn --arg k "$key" --argjson s "$sent" '{key: $k, reasons: $ARGS.positional, sent: $s}' --args "${reasons[@]}")"
  add fired "$(jq -cn --arg k "$key" --arg l "$line" --argjson s "$sent" '{key: $k, line: $l, sent: $s}')"
  if [ "$hit" = true ] && [ "$(jq -r .ends <<<"$c")" = first-fire ]; then
    event ended "$(jq -cn --arg k "$key" '{key: $k, why: "first-fire"}')"; add ended "$(jq -cn --arg k "$key" '{key: $k, why: "first-fire"}')"
  fi
done < <(jq -c '.checks[]' <<<"$doc")

# Under the lock, re-read: a check dropped, or replaced by a new `check` of its slug
# (another `created_at`), meanwhile is left as it is now.
sa_update "$ledger" '(.checks // {}) as $was | .checks = ($was
    | with_entries(select(.key as $k | (($gone | index($k)) == null) or $was[$k].created_at != $read[$k].created_at))
    | reduce ($u | to_entries[]) as $e (.; if .[$e.key].created_at == $e.value.created_at then .[$e.key] += $e.value else . end))' \
  --argjson gone "$(jq -c '[.ended[].key]' <<<"$answer")" --argjson u "$updates" --argjson read "$(jq -c '.checks' <<<"$doc")"
printf '%s\n' "$answer"
