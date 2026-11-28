#!/usr/bin/env bash
# super-agent's `watch` on a thread that is still working at rest: one on the waiting
# line, one T3 reports `waiting`, one on a usage-limit line, and a PR merging while its
# thread runs. Driven over fake `t3` and `gh` on PATH (tests/super-agent-fake.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-watch-lib.sh
old=2020-01-01T00:00:00Z # past any window below: no clock read

# --- a rest that ends on the waiting line is running until the window passes ---
# Ship's run contract tells a run that ends a turn to wait on its own background work to
# say so in a last line of this exact text. 2099 is inside any window, 2020 past
# the 60 s one, so no case reads the clock.
wl='Waiting on my own background work.'
soon=2099-01-01T00:00:00Z
fixture
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$wl" $soon
check "a thread at rest on the waiting line is no run-finished inside the window" "null timeout" "$(event "$(W --timeout 2 --stall-window 60)")"
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$(printf 'Checks started.\n\n%s\n' "$wl")" $soon
check "prose above the line does not matter, only the last line" "null timeout" "$(event "$(W --timeout 2 --stall-window 60)")"
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$wl" $old
check "past the window the rest is stall-window, not run-finished" "$repo#5 stall-window" "$(event "$(W --timeout 5 --stall-window 60)")"
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$wl more" $soon
check "a last line that only starts with the waiting line is a finished run" "$repo#5 run-finished" "$(event "$(W --timeout 5 --stall-window 60)")"
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$(printf '%s\nPR: https://x/7\n' "$wl")" $soon
check "the waiting line above another line is a finished run" "$repo#5 run-finished" "$(event "$(W --timeout 5 --stall-window 60)")"
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$wl"
check "a thread with no update stamp cannot be timed, so its rest is run-finished" "$repo#5 run-finished" "$(event "$(W --timeout 5 --stall-window 60)")"
# the window's edge, with the clock taken from the test
edge=$(date -u -d "$soon" +%s) # a fixed stamp converted, no clock read
fixture
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$wl" $soon
check "one second inside the wait window it is still waiting" "null timeout" "$(event "$(SA_NOW=$((edge + 59)) W --timeout 2 --wait-window 60)")"
check "at the wait window it is a stall-window" "$repo#5 stall-window" "$(event "$(SA_NOW=$((edge + 60)) W --timeout 5 --wait-window 60)")"
check "past the stall window, inside the wait window, it is still waiting" "null timeout" "$(event "$(SA_NOW=$((edge + 61)) W --timeout 2 --stall-window 60 --wait-window 120)")"
check "at the wait window, past the stall window, it is a stall-window" "$repo#5 stall-window" "$(event "$(SA_NOW=$((edge + 120)) W --timeout 5 --stall-window 60 --wait-window 120)")"
bash "$s/ledger.sh" --ledger "$led" set "$repo#5" stalls 3 >/dev/null
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$wl" $old
check "an entry at 3 stalls stays quiet past the window too" "null timeout" "$(event "$(W --timeout 2 --stall-window 60)")"

# --- T3's `waiting` status: a turn ended on a task it awaits is running ---------
fixture
sa_thread t-5 waiting 1 0 /wt/5 feat/x-5 "That poll and CI are running in the background." $old
check "a waiting thread off the waiting line, past both windows, raises nothing" "null timeout" "$(event "$(W --timeout 2 --stall-window 60 --wait-window 60)")"
bash "$s/ledger.sh" --ledger "$led" set "$repo#5" rest_since "\"$old\"" >/dev/null
check "nor a stall-window from an old rest_since" "null timeout" "$(event "$(W --timeout 2 --stall-window 60 --wait-window 60)")"
fixture
sa_thread t-5 completed 1 0 /wt/5 feat/x-5 "That poll and CI are running in the background." $old
check "the same rest with status completed is run-finished" "$repo#5 run-finished" "$(event "$(W --timeout 5 --stall-window 60 --wait-window 60)")"
check_rc "--wait-window refuses 0" 2 "$(W --wait-window 0 >/dev/null 2>&1; echo $?)"
check_rc "--wait-window refuses a non-integer" 2 "$(W --wait-window x >/dev/null 2>&1; echo $?)"

# --- a rest on a usage-limit line is running until its reset plus the window ----
# The 2020 rest is 02:00 in Cairo (UTC+2), so "resets 6:10pm" is 16:10Z that day.
limit="You've hit your 5-hour limit · resets 6:10pm (Africa/Cairo)"
reset=$(date -u -d 2020-01-01T16:10:00Z +%s) # a fixed stamp converted, no clock read
fixture
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$limit" $old
check "a limit rest is no run-finished before its reset" "null timeout" "$(event "$(SA_NOW=$((reset - 3600)) W --timeout 2 --stall-window 60)")"
check "and no stall-window one second inside reset plus the window" "null timeout" "$(event "$(SA_NOW=$((reset + 59)) W --timeout 2 --stall-window 60)")"
check "at reset plus the window it is a stall-window" "$repo#5 stall-window" "$(event "$(SA_NOW=$((reset + 60)) W --timeout 5 --stall-window 60)")"

# --- a PR merging while its thread runs raises one event ------------------------
fixture
sa_pr_merged_at $repo feat/x-5 $soon
out=$(W --timeout 2 --stall-window 60)
check "a merge inside the bound, thread still running, is no event" "null timeout" "$(event "$out")"
sa_thread t-5 idle 1 0 /wt/5 feat/x-5
out=$(W --timeout 5 --stall-window 60)
check "the thread resting is the one event, pr-merged" "$repo#5 pr-merged" "$(event "$out")"
bash "$s/reconcile.sh" --ledger "$led" >/dev/null
check "and the entry it settled raises no second one" "null timeout" "$(event "$(W --timeout 2 --stall-window 60)")"
fixture
sa_pr_merged_at $repo feat/x-5 $old
check "a merge past the bound is pr-merged though the thread still runs" "$repo#5 pr-merged" "$(event "$(W --timeout 5 --stall-window 60)")"
fixture
sa_pr_merged_at $repo feat/x-5 $soon
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "$wl" $soon
check "a merge with its thread waiting on the waiting line is no event inside the bound" "null timeout" "$(event "$(W --timeout 2 --stall-window 60)")"
fixture
sa_pr_merged_at $repo feat/x-5 $soon
check "a merge one second inside the bound is no event" "null timeout" "$(event "$(SA_NOW=$((edge + 59)) W --timeout 2 --stall-window 60)")"
check "a merge at the bound is pr-merged" "$repo#5 pr-merged" "$(event "$(SA_NOW=$((edge + 60)) W --timeout 5 --stall-window 60)")"

finish
