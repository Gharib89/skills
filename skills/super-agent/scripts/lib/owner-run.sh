# The owner-run reminder's due test, sourced by `reconcile.d/verdict.sh`
# and `watch.d/woken.sh`: one definition that
# `reconcile` (which lists the `owner-run` row and stamps `owner_run_reminded`) and
# `watch` (which wakes `owner-run-due` for it) both read, so the wake and the row
# cannot disagree on the 3-day threshold.

# sa_owner_run_due <entry> <now in seconds>: the entry is owner-run, has been for 3
# days (`owner_run_since`) and was not yet reminded.
sa_owner_run_due() {
  jq -e --argjson now "$2" '.owner_run == true and .owner_run_reminded != true and .owner_run_since != null
    and $now - (.owner_run_since | fromdateiso8601) >= 3 * 86400' <<<"$1" >/dev/null
}
