# While the owner is away or in off hours the watcher holds a change that is no urgent
# action, sourced by `watch` (the rule is `woken` in watch.d/woken.sh): `held_poll`
# reads the posture each poll and ends a pending hold, which wakes the super agent with
# one `held` event once --hold seconds pass since the first held change, or at once when
# the owner is present again.

# shellcheck disable=SC2154  # ledger, fleet and hold come from watch.sh
# shellcheck disable=SC2034  # posture_held, hold_since and hold_start are read by woken.sh

source "$(dirname "${BASH_SOURCE[0]}")/../lib/posture.sh" || sa_tooling "cannot source lib/posture.sh"

posture_held=false hold_since='' hold_start=0

held_poll() {
  local p
  p=$(sa_posture "$ledger" "$fleet") || { printf '%s\n' "$p"; exit 2; }
  posture_held=$(jq -r '.kind != "present"' <<<"$p")
  [ -n "$hold_since" ] || return 0
  # $SECONDS, not the pinned clock: a test's SA_NOW must not freeze the hold
  if ! $posture_held || [ $((SECONDS - hold_start)) -ge "$hold" ]; then
    jq -cn --arg s "$hold_since" '{key: null, thread: null, event: "held", since: $s}'
    exit 0
  fi
}

# held_mark: the first held change starts the hold's clock.
held_mark() {
  [ -z "$hold_since" ] || return 0
  hold_since=$(jq -rn --argjson s "$(sa_now_s)" '$s | todate')
  hold_start=$SECONDS
}
