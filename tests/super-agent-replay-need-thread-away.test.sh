#!/usr/bin/env bash
# Replay: a blocking need raised while away reached the owner's phone as the pinned
# thread's `Done` (24 Nov, measured in issues #1363 and #1364; decision #1364, slice #1398).
# A phone notification shows a thread's title and `Input`, `Approval` or `Done`, never a
# word of the message, so the needs-you message at the end of a turn looked like any other
# turn end and the blocked ticket waited for the owner to open the app. The incident
# version is the scripts at 8ab4abf5 (ship-run v0.97.0), where status raises the need into
# the pinned thread's block and starts nothing else. Fixed: while the posture is away,
# status starts one small need thread per blocking need through the fleet's start command;
# an offer starts none, and neither does a need whose own thread already waits on the owner
# (a pending request count above 0), which the phone already shows as `Input`. The fixture
# is hand-built (the ledger by jq) on the fake `t3` (tests/super-agent-fake.sh), and the
# run is status.sh alone, the hook the super agent posts its block from.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-need-thread-lib.sh

fresh
# 5 a blocking need no thread of its own waits on, 41 an offer, 7 a blocking need whose thread asks the owner
jq -c --arg r "$repo" '.entries["\($r)#7"] = {key: "\($r)#7", repo: $r, number: 7, thread: "t-7", worktree: "/wt/7", branch: "b-7",
    stage: "running", launched_at: "2026-11-23T13:00:00Z", observed: {status: "running", run_count: 1, pending: 1, pr: {number: null, state: "none"}}}
  | .needs = [
    {key: "\($r)#5", action: "Merge widgets#5 with 1 review finding open", reason: "merge-gate", class: "blocking", why: "one finding is open",
     options: [{label: "Merge it", consequence: "the finding is minor"}, {label: "Hold it", consequence: "fix the finding first"}],
     answer_in: null, since: "2026-11-23T13:00:00Z", alerted: null, reminded: null},
    {key: "\($r)#41", action: "Close widgets#41 as a duplicate of widgets#39", reason: "ask-first", class: "offer", why: "same loss",
     options: [{label: "Close it", consequence: "with a comment"}, {label: "Leave it open", consequence: null}],
     answer_in: null, since: "2026-11-23T13:00:00Z", alerted: null, reminded: null},
    {key: "\($r)#7", action: "Approve the permission hold on widgets#7", reason: "permission-hold", class: "blocking", why: "its thread asks you",
     options: [{label: "Approve it", consequence: "the thread continues"}, {label: "Deny it", consequence: null}], answer_in: null,
     since: "2026-11-23T13:00:00Z", alerted: null, reminded: null}]' "$led" > "$led.new" && mv "$led.new" "$led"
sa_thread t-7 running 1 1 /wt/7 b-7
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
out=$(S)
check "away: the status run raises the blocking needs and the offer, as before" 3 "$(jq '.raised | length' <<<"$out")"
check "a blocking need raised while away starts exactly one need thread" 1 "$(starts)"
check "it is the blocking need with no thread of its own waiting, titled as the question" \
  "t3 thread start proj-1 - --title Merge widgets#5 with 1 review finding open? --provider claudeAgent --model claude-haiku-5-5 --json" \
  "$(grep '^t3 thread start' "$SA_FAKE/calls")"
check "its id is on the need, the offer and the held need have none" '["th-new-1",null,null]' \
  "$(jq -c '[.needs[] | .need_thread.id // null]' "$led")"

finish
