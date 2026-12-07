# The linked-machine half of `watch`, sourced by it once its flags and ledger are
# read: each poll reads every linked machine once, and one that stays unreadable
# past `down_after` ends the watch with `machine-unreadable`.

# shellcheck disable=SC2154  # ledger, fleet and open come from watch.sh

# A linked machine that cannot be read: the 300 s offer's state and the scorecard's log.
down_file="$ledger.ssh-down" rlog="$(dirname "$ledger")/remote-watch.jsonl"
down_after=300
# shellcheck disable=SC2034  # rest_logged is read by watch.sh
rest_logged='{}' # {<key>: <rest_at>}, each linked-machine rest logged once (Bash 3.2: no associative array)
rlog_line() { # <jq filter> [<jq args>...]: one line of the remote log, stamped `at`
  local f=$1; shift
  jq -cn --argjson now "$(sa_now_s)" "$@" "{at: (\$now | todate)} + ($f)" >> "$rlog" 2>/dev/null || true
}

# remote_poll: read every linked machine once (an owner-run entry's thread is the owner's,
# so not read); log and hold each unreadable one, drop every other machine (read fine,
# or no open entry left on it), and exit once with `machine-unreadable` past `down_after`.
remote_poll() {
  local state now m
  sa_remote_read "$fleet" "$(jq -c '[.[] | select(.owner_run != true)]' <<<"$open")"
  state=$(jq -c 'objects' "$down_file" 2>/dev/null) || state=''
  [ -n "$state" ] || state='{}'
  now=$(sa_now_s)
  while IFS= read -r m; do
    rlog_line '{event: "unreadable", machine: $d.machine, environment_id: $e, reason: $d.reason}' --argjson d "$(jq -c --arg e "$m" '.[$e]' <<<"$sa_remote_down")" --arg e "$m"
  done < <(jq -r 'keys[]' <<<"$sa_remote_down")
  state=$(jq -c --argjson d "$sa_remote_down" --argjson now "$now" '
    [$d | to_entries[] | {key: (.value.machine // .key), value: .value.reason}] as $down
    | with_entries(select(.key as $k | any($down[]; .key == $k)))
    | reduce $down[] as $x (.; .[$x.key] = (.[$x.key] // {since: $now, offered: false}) + {reason: $x.value})' <<<"$state")
  m=$(jq -r --argjson now "$now" --argjson a "$down_after" 'first(to_entries[] | select(.value.offered != true and $now - .value.since >= $a) | .key) // empty' <<<"$state")
  [ -z "$m" ] || state=$(jq -c --arg m "$m" '.[$m].offered = true' <<<"$state")
  if [ "$state" = '{}' ]; then rm -f "$down_file"; else printf '%s\n' "$state" > "$down_file"; fi
  [ -n "$m" ] || return 0
  jq -cn --arg m "$m" --argjson s "$state" '{key: null, thread: null, event: "machine-unreadable", machine: $m, reason: $s[$m].reason, since: ($s[$m].since | todate)}'
  exit 0
}
