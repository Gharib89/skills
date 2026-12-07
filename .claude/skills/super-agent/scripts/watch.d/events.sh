# The two judgements of a `watch` poll, sourced by it once its flags are read: an
# entry's change from its baseline, and its stall window.

# shellcheck disable=SC2154  # window and wait_window come from watch.sh

# change_of <observed> <snapshot>: the change from the baseline to the snapshot,
# the PR's end first since it outranks a run that finished with it.
change_of() {
  jq -rn --argjson o "$1" --argjson n "$2" --argjson w "$window" --argjson ww "$wait_window" --argjson now "$(sa_now_s)" "$sa_jq_active"'
    (($n.pr.merged_at // null) | if . == null then 0 else (try fromdateiso8601 catch 0) end) as $merged
    # a merge with its thread still working is no wake yet: the thread resting
    # or the bound passing is the one event (a thread on a machine this poll could not read is `stale`, so not held)
    | if $n.pr.state == "merged" and $o.pr.state != "merged" then
        (if ($n.stale != true) and ($n | active($w; $ww; $now)) and $now - $merged < $w then empty else "pr-merged" end)
    elif $n.pr.state == "closed" and $o.pr.state != "closed" then "pr-closed"
    # a readable thread reports its own PR and checks; only a stale one is woken by them
    elif $n.stale == true and ($n.pr | has("checks")) and $n.pr.state == "open" and $o.pr.state == "none" then "pr-opened"
    elif $n.stale == true and ($n.pr | has("checks")) and $n.pr.state == "open" and $o.pr.state == "open" and $n.pr.checks == "done" and ($o.pr.checks != "done" or $o.pr.head != $n.pr.head) then "checks-finished"
    elif $n.pending > $o.pending then "pending-approval"
    elif ($n.waiting | not) and ($n.limit_reset == null) and ($n | running | not) and (($o | running) or $n.run_count > $o.run_count) then "run-finished"
    else empty end'
}

# stall_window_of <entry> <snapshot>: `stall-window` for an entry that has rested
# past the window with nothing else to report. A rest on the waiting line is timed
# from the thread's own last update, since no `run-finished` woke a reconcile to
# stamp `rest_since`, and by the wait window; a merged entry rests into `run-finished`, bar that one.
stall_window_of() {
  jq -rn --argjson e "$1" --argjson n "$2" --argjson w "$window" --argjson ww "$wait_window" --argjson now "$(sa_now_s)" "$sa_jq_active"'
    # the window of a steered entry runs from the later of its rest and the wake that last asked
    ([$e.rest_since, (if $e.steered == true and $e.rest_since != null then $e.steered_asked_at else null end)] | map(select(. != null) | fromdateiso8601) | max) as $rs
    | (if $n.waiting then ([$rs, $n.rest_at] | map(select(. != null)) | max)
       elif $n.limit_reset != null then ([$rs, $n.limit_reset] | map(select(. != null)) | max) else $rs end) as $since
    | if $since != null and ($e.owner_run != true) and ($e.interactive != true) and ($e.asked != true) and ($n.pr.state != "merged" or $n.waiting) and ($e.stalls // 0) < 3 and ($n | running | not) and $n.pending == 0
       and $now - $since >= (if $n.waiting then $ww else $w end) then "stall-window" else empty end'
}
