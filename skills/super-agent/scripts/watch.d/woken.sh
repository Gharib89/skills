# Which events end the watch, sourced by `watch`: a checks-finished, pr-opened,
# stall-window or owner-run-due is reconciled here first, and wakes the super agent only when that
# answer holds a changed row or an owed action (`changed` in lib/changed.sh).

# shellcheck disable=SC2154  # key, ledger, window, wait_window and pass come from watch.sh
# shellcheck disable=SC2034  # summary and text are printed by watch.sh

# `sa_owner_run_due`, the test for `owner-run-due`, shared with reconcile.
source "$(dirname "${BASH_SOURCE[0]}")/../lib/owner-run.sh" || sa_tooling "cannot source lib/owner-run.sh"

# woken <event> <entry> <snapshot>: whether this event wakes the super agent. A
# checks-finished, pr-opened, stall-window or owner-run-due does only when its own reconcile prints a
# changed row or an owed action, which it then prints; a look already held quiet stays so.
quiet='{}'
woken() {
  case $1 in checks-finished|pr-opened|stall-window|owner-run-due) ;; *) return 0 ;; esac
  local fp ans held c
  fp=$(jq -cn --arg e "$1" --argjson x "$2" --argjson o "$3" '[$e, $x.rest_since, $x.stalls, $x.error, $o] | tostring')
  [ "$(jq -r --arg k "$key" --arg f "$fp" '.[$k] == $f' <<<"$quiet")" != true ] || return 1
  ans=$(bash "$(dirname "${BASH_SOURCE[0]}")/../reconcile.sh" --ledger "$ledger" --stall-window "$window" --wait-window "$wait_window" ${pass[@]+"${pass[@]}"} 2>/dev/null) \
    || { summary='' text=''; return 0; }
  sa_answer "$ans"
  held=$(sa_held "$ledger")
  # a read that fails is never a verdict: it wakes
  c=$(jq -r --argjson held "$held" "$sa_jq_norm$sa_jq_changed"'changed($held; false)' <<<"$summary") || { summary='' text=''; return 0; }
  [ "$c" != true ] || return 0
  quiet=$(jq -c --arg k "$key" --arg f "$fp" '.[$k] = $f' <<<"$quiet")
  return 1
}
