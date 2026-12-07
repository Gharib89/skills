# Which events end the watch, sourced by `watch`: a checks-finished, pr-opened,
# stall-window or owner-run-due is reconciled here first, and wakes the super agent only when that
# answer holds a changed row or an owed action (`changed` in lib/changed.sh).

# shellcheck disable=SC2154  # key, ledger, window, wait_window and pass come from watch.sh
# shellcheck disable=SC2034  # summary and text are printed by watch.sh

# owner_run_due <entry>: an owner-run entry's 3-day "watch or drop?" reminder is due, the
# test `reconcile_owner_run_reminder` (reconcile.d/verdict.sh) lists its row by. Its wake
# is reconciled here first, which stamps `owner_run_reminded`: one wake, the one row.
owner_run_due() {
  jq -e --argjson now "$(sa_now_s)" '.owner_run == true and .owner_run_reminded != true and .owner_run_since != null
    and $now - (.owner_run_since | fromdateiso8601) >= 3 * 86400' <<<"$1" >/dev/null
}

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
