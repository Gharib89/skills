#!/usr/bin/env bash
# What the wake command does on its own, over the fakes and tests/super-agent-wake-lib.sh's
# fixture (one merged entry owed its cleanup, one ready row): a row it cannot launch
# without a question, or whose start fails, becomes an escalate row with its reason and
# is left as it was; a cleanup it cannot do stays the model's; the text is the last
# output; the watcher runs when it returns, whatever it did, and wakes this thread on its
# exit. Route asks only on a raise, which the wake command never passes, and place
# never asks, so `no_instance` is the question case. The case where everything goes
# through is the replay's (tests/super-agent-replay-wake-command.test.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
source tests/super-agent-wake-lib.sh

# W: the wake command on the fixture's ledger; J: its JSON line; E <key>: that key's escalate rows
W() { wake_cmd 2>>"$tmp/err"; }
J() { sed -n 1p <<<"$out"; }
E() { J | jq -c --arg k "$1" '[(.summary.escalate // [])[] | select(.key == $k) | {reason, launch: .detail.launch}]'; }
# fresh: the fixture again, the last case's watcher stopped
fresh() { sa_stop_watcher "$led"; rm -f "$led.watch"; reset; rm -rf "$SA_FAKE/started"; wake_fixture; open_entry; }
# open_entry: ticket 4 running, so a watcher is owed whatever the wake does to 3 and 9
open_entry() {
  bash "$s/ledger.sh" --ledger "$led" add --repo acme/widgets --number 4 --thread t-4 --worktree /wt/4 --branch feat/x-4 --area src/four >/dev/null
  sa_thread t-4 running 1 0 /wt/4 feat/x-4; sa_pr acme/widgets feat/x-4 none; issue 4 "widgets: four" ready-for-agent S
}
# untouched: the ready row is back in the waiting list as it was, and no entry holds its key
untouched() { jq -r '"\([.waiting[] | select(.key == "acme/widgets#9") | .reason] | join(",")) \(.entries | has("acme/widgets#9"))"' "$led"; }

# --- route answers with a question: the owner decides, nothing is launched ------
fresh
quota_with 0.8 failed
out=$(W)
check "no instance able to launch is an escalate row, the need word for route's reason" '[{"reason":"no-instance","launch":"no_instance"}]' "$(E acme/widgets#9)"
check "nothing is started" 0 "$(grep -c 'thread start' "$SA_FAKE/calls")"
check "and the row stays waiting" "queued false" "$(untouched)"
check "the row is no longer ready in the summary: its escalate row carries it" 0 "$(J | jq '.summary.ready | length')"
check "the watcher runs whatever the wake did" yes "$(watcher_runs)"
L_need() { bash "$s/ledger.sh" --ledger "$led" need acme/widgets#9 --action "Pick widgets#9 instance" --reason no-instance --why "no instance can launch" --option "Wait" --option "Drop it" >/dev/null; }
L_need; n=$(grep -c 'issues/9/comments' "$SA_FAKE/calls")
out=$(W)
check "with its need recorded the row is left to the model, not tried again" "[] $n" "$(E acme/widgets#9) $(grep -c 'issues/9/comments' "$SA_FAKE/calls")"

# --- a start that fails is undone -------------------------------------------------
fresh
out=$(SA_T3_START_RC=1 W)
check "a failed start is an escalate row naming it" '[{"reason":"launch","launch":"start-failed"}]' "$(E acme/widgets#9)"
check "with t3's error in its detail" "fake t3: start failed" "$(J | jq -r '.summary.escalate[] | select(.key == "acme/widgets#9") | .detail.error')"
check "the entry launch wrote is dropped and the row put back" "queued false" "$(untouched)"
check "the cleanup still went through" false "$(jq '.entries["acme/widgets#3"].cleanup_owed' "$led")"
check "the watcher runs" yes "$(watcher_runs)"

# --- a launch that dies with no answer line -------------------------------------------
fresh
cp -R "$s" "$tmp/dead" && printf '#!/usr/bin/env bash\necho "launch: died" >&2; exit 1\n' > "$tmp/dead/launch.sh"
out=$(s=$tmp/dead W)
D9() { J | jq -c '.summary.escalate[] | select(.key == "acme/widgets#9") | {reason, launch: .detail.launch, error: .detail.error}'; }
check "a launch that answers no JSON line escalates as launch, launch's reason error, its stderr the error" \
  '{"reason":"launch","launch":"error","error":"launch: died"}' "$(D9)"
sa_stop_watcher "$led"
fresh
printf '#!/usr/bin/env bash\necho "{\\"error\\": \\"cannot read acme/widgets#9\\"}"; echo noise >&2; exit 2\n' > "$tmp/dead/launch.sh"
out=$(s=$tmp/dead W)
check "a launch that exits on a tooling error carries that error, not its stderr" \
  '{"reason":"launch","launch":"error","error":"cannot read acme/widgets#9"}' "$(D9)"
sa_stop_watcher "$led"
fresh
printf '#!/usr/bin/env bash\necho "{\\"launch\\": false, \\"reason\\": \\"ask\\", \\"detail\\": \\"which area?\\"}"; echo noise >&2; exit 1\n' > "$tmp/dead/launch.sh"
out=$(s=$tmp/dead W)
check "a refusal with a reason keeps its detail, and stderr is no error" \
  '{"reason":"launch","launch":"ask","error":null,"detail":"which area?"}' \
  "$(J | jq -c '.summary.escalate[] | select(.key == "acme/widgets#9") | {reason, launch: .detail.launch, error: .detail.error, detail: .detail.detail}')"
sa_stop_watcher "$led"

# --- a placement on another machine is the model's -------------------------------
fresh
sa_load 9 1024
out=$(W)
check "a remote placement is an escalate row naming the machine" '{"reason":"launch","launch":"remote","machine":"box"}' \
  "$(J | jq -c '.summary.escalate[] | select(.key == "acme/widgets#9") | {reason, launch: .detail.launch, machine: .detail.machine}')"
check "nothing is started here, and the row is put back" "0 queued false" "$(grep -c 'thread start' "$SA_FAKE/calls") $(untouched)"

# --- no T3 project known for the repo ----------------------------------------------
fresh
rm "$SA_FAKE/threads/t-3.json"
out=$(W)
check "no readable thread of the repo is no-project, before launch claims anything" '[{"reason":"no-project","launch":null}] 0' \
  "$(E acme/widgets#9) $(grep -c 'issues/9/comments' "$SA_FAKE/calls")"
check "and a cleanup whose thread cannot be read stays the model's" "acme/widgets#3 true" \
  "$(J | jq -r '.summary.cleanup[0].key') $([ -d "$wt" ] && echo true)"

# --- a cleanup the wake cannot do ---------------------------------------------------
fresh
sa_thread t-3 running 2 0 "$wt" feat/old-3; with_project t-3 p-widgets
out=$(W)
check "a thread still running keeps its worktree and its cleanup row" "acme/widgets#3 true true" \
  "$(J | jq -r '.summary.cleanup[0].key') $([ -d "$wt" ] && echo true) $(jq '.entries["acme/widgets#3"].cleanup_owed' "$led")"
fresh
bash "$s/ledger.sh" --ledger "$led" set acme/widgets#3 worktree "\"$tmp/repo/main\"" >/dev/null
out=$(W)
check "a removal worktree.sh refuses is an escalate row, reason cleanup" '[{"reason":"cleanup","launch":null}]' "$(E acme/widgets#3)"
check "and the cleanup stays owed" true "$(jq '.entries["acme/widgets#3"].cleanup_owed' "$led")"
fresh
echo draft > "$wt/notes.txt"
out=$(W)
check "a worktree worktree.sh keeps is a settle row naming why, the worktree left" "dirty true" \
  "$(J | jq -r '.summary.settle[] | select(.key == "acme/widgets#3") | .kept') $([ -d "$wt" ] && echo true)"

# --- the text is the last output ------------------------------------------------------
fresh
out=$(W)
check "the row is launched with the areas it was queued with" '["src/gadget"]' "$(jq -c '.entries["acme/widgets#9"].areas' "$led")"
check "after a launch the text is the block, its last line the last output" "Quota claudeAgent: weekly 80%, 5 hour 90%" "$(tail -1 <<<"$out")"
out=$(W)
check "a wake with nothing changed prints the no-change line, and nothing after it" "No change: 2 running" "$(sed 1d <<<"$out")"
check "and ends the turn: nothing to judge, the watcher running" "true true" "$(J | jq -r '"\(.end_turn) \(.watcher.running)"')"
# a wake that launches while the owner is away posts the away line, as reconcile's text does
fresh
printf '{"away": {"since": 0, "until": 9999999999}}\n' > "$tmp/posture.json"
out=$(W)
check "a wake that launched while away posts the away line" "1 Away since" "$(J | jq '.acted.launched | length') $(sed 1d <<<"$out" | cut -c1-10)"
printf '{"present_until": 9999999999}\n' > "$tmp/posture.json"

# --- the quota read: refreshed before a launch, never on a wake with none -----------
jq -c '.wake = "kept"' "$quota" > "$tmp/q" && mv "$tmp/q" "$quota"
SA_WAKE_ID=u bash "$s/wake.sh" --ledger "$led" --fleet "$fleet" --quota "$quota" --machine home >/dev/null 2>>"$tmp/err"
check "a wake with nothing to launch reads no quota" kept "$(jq -r .wake "$quota")"

# --- the watcher wakes this thread when it exits -------------------------------------
sa_stop_watcher "$led"; rm -f "$led.watch"
sa_thread th-new-1 idle 2 0 "$SA_FAKE/wt/feat/add-a-gadget-9" feat/add-a-gadget-9 "Stopped."
timeout 20 bash "$s/watch.sh" --ledger "$led" --interval 1 --recheck 0 --wake th-super >"$tmp/w.out"
check "an event exit sends the wake line to the super agent's own thread" 1 \
  "$(grep -c '^t3 thread send th-super Watcher: run-finished on acme/widgets#9. Run the wake command.$' "$SA_FAKE/calls")"
check "and prints the watch's own answer" run-finished "$(sed -n 1p "$tmp/w.out" | jq -r .event)"

fresh
SA_WAKE_ID=u bash "$s/wake.sh" --ledger "$led" --fleet "$fleet" --quota "$quota" --machine home >/dev/null 2>>"$tmp/err"
check "a wake with a ready row reads quota again first, under its own wake id" wake-u "$(jq -r .wake "$quota")"

# --- no open entry: no watcher is owed -----------------------------------------------
fresh
bash "$s/ledger.sh" --ledger "$led" drop acme/widgets#4 >/dev/null
quota_with 0.8 failed
out=$(W)
check "with no open entry none is owed and none runs: a watch has nothing to poll" "false none no" \
  "$(J | jq -r '"\(.watcher.running) \(.watcher.owed)"') $(watcher_runs)"

finish
