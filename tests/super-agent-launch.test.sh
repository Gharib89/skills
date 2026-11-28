#!/usr/bin/env bash
# super-agent's `launch` and `launch record`, driven through their command lines
# over the fake `t3` and `gh` (tests/super-agent-fake.sh): the launch call prints the
# whole `t3_thread_launch` argument object built from the claim, the saved quota
# read, the route, the placement and the launch message, or names why it did not launch
# (each reason, no argument object); `record` writes the ledger entry with the
# fleet's machine key and the routed tier's model and effort, then reconciles. The
# end of the file runs launch, record, reconcile and status in a row.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
scope=--whole-repo
unlaunch=1 # each case reads one launch's answer; the launching entry is super-agent-launch-prerecord's

# --- the contract every script keeps ------------------------------------------
out=$(bash "$s/launch.sh" --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage line" "usage: launch" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
check "--help writes nothing on stderr" "" "$(cat "$tmp/err")"
out=$(bash "$s/launch.sh" --bogus 2>/dev/null); rc=$?
check "a bad key answers the usage line" "$(sed -n 1p <<<"$(bash "$s/launch.sh" --help)")" "$(jq -r .error <<<"$out")"
check_rc "a bad key exits 2" 2 "$rc"
reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
check_rc "a missing flag exits 2" 2 "$(bash "$s/launch.sh" "$repo#7" --fleet "$fleet" --ledger "$led" >/dev/null 2>&1; echo $?)"
check_rc "a wanted answer that is neither yes nor no exits 2" 2 "$(L 7 --wanted maybe >/dev/null 2>&1; echo $?)"
check_rc "a raise that is no number exits 2" 2 "$(L 7 --raise x >/dev/null 2>&1; echo $?)"
check_rc "record with no launch file and no task is an unrecorded launch, exit 1" 1 "$(bash "$s/launch.sh" record --thread t --ledger "$led" >/dev/null 2>&1; echo $?)"
check_rc "record with a launch file that is not there exits 2" 2 "$(bash "$s/launch.sh" record --launch "$tmp/none.json" --thread t --ledger "$led" >/dev/null 2>&1; echo $?)"

# --- a ready ticket: the whole argument object ----------------------------------
reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
out=$(L 7 --area skills/widgets --note "Mind the flaky test." --out "$out_f"); rc=$?
check_rc "a launch exits 0" 0 "$rc"
check "it launches a ship of the labelled size, on a fresh claim" '{"launch":true,"kind":"ship","size":"L","size_source":"label","claim":"taken"}' \
  "$(jq -c '{launch, kind, size, size_source, claim}' <<<"$out")"
check "the title is the repo and the slug" "widgets#7 add-a-frobnicator-to-the" "$(jq -r .args.title <<<"$out")"
check "the worktree strategy names the base and the branch /ship-run would" \
  '{"type":"worktree","baseRef":"main","branch":"fix/add-a-frobnicator-to-the-7","startFromOrigin":true}' "$(jq -c .args.workspaceStrategy <<<"$out")"
check "L starts on the third rung, on route's instance, options an array" \
  '{"instanceId":"claudeAgent","model":"claude-opus-5-5","options":[{"id":"effort","value":"high"}]}' "$(jq -c .args.modelSelection <<<"$out")"
check "a local launch carries no environment id" false "$(jq '.args | has("environmentId")' <<<"$out")"
check "with --note the message is the invocation plus one Note: line, nothing else" "$(printf '/ship-run 7\nNote: Mind the flaky test.')" "$(jq -r .args.message <<<"$out")"
check "the argument only an MCP read fills is named" '["projectId"]' "$(jq -c .needs <<<"$out")"
check "the record block holds what the ledger will carry" \
  '{"key":"acme/widgets#7","kind":"ship","machine":"home","environment_id":null,"instance_id":"claudeAgent","model":"claude-opus-5-5","effort":"high","areas":["skills/widgets"],"branch":"fix/add-a-frobnicator-to-the-7","job":"code","routed":"route"}' "$(jq -c .record <<<"$out")"
check "--out wrote the same answer" "$(jq -c . <<<"$out")" "$(jq -c . "$out_f")"
check "the claim comment was posted" 1 "$(grep -c -- '-X POST' "$SA_FAKE/calls")"
check "and nothing was assigned" 0 "$(grep -c 'assignees' "$SA_FAKE/calls")"
issue 13 "widgets: tidy the pipeline" ready-for-agent S refactor
check "a refactor ticket branches as refactor, the type its label names" "refactor/tidy-the-pipeline-13" "$(L 13 --area skills/widgets | jq -r .args.workspaceStrategy.branch)"
issue 14 "widgets: bump a tool" ready-for-agent S chore
check "a chore ticket branches as chore" "chore/bump-a-tool-14" "$(L 14 --area skills/widgets | jq -r .args.workspaceStrategy.branch)"

reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
check "a model the owner names rides into modelSelection, the record owner-routed" 'claude-x owner' \
  "$(L 7 --area skills/widgets --model claude-x | jq -r '"\(.args.modelSelection.model) \(.record.routed)"')"

# --- a triage ticket with no Size label ------------------------------------------
issue 11 "Something is off" needs-triage
out=$(L 11)
check "a needs-triage ticket takes /triage, a triage/ branch and the default size M" '["/triage 11","triage/something-is-off-11","M","default"]' \
  "$(jq -c '[(.args.message | split("\n")[0]), .args.workspaceStrategy.branch, .size, .size_source]' <<<"$out")"
# The triage skill is upstream, so no SKILL.md this repo owns can tell a triage run the
# waiting line: the launch message carries one contract line for it (ADR 0020).
waitl=$(sed -n "s/^sa_waiting_line='\(.*\)'\$/\1/p" "$s/_lib.sh")
check "without --note a triage message is the invocation, then one contract line holding the waiting line" 2 "$(jq -r .args.message <<<"$out" | wc -l)"
check "the triage message's first line is the invocation" "/triage 11" "$(jq -r '.args.message | split("\n")[0]' <<<"$out")"
check "the triage contract line holds sa_waiting_line's exact text" 1 "$(jq -r '.args.message | split("\n")[1]' <<<"$out" | grep -cF -- "\`$waitl\`")"
check "the triage contract line says the final message is the outcome, never the waiting line" 1 \
  "$(jq -r '.args.message | split("\n")[1]' <<<"$out" | grep -c 'final message is the triage outcome, never that line')"
withnote=$(L 11 --note "Look at the logs first." | jq -r .args.message)
check "with --note the Note: line follows the contract line and ends the message" "Note: Look at the logs first." "$(tail -1 <<<"$withnote")"
check "with --note the triage message is still the invocation, the contract line and the note" 3 "$(wc -l <<<"$withnote")"
reset; issue 12 "Another one" ready-for-agent
check "without --note a ship message is the invocation alone" "/ship-run 12" "$(L 12 | jq -r .args.message)"
check "with --note a ship message is the invocation plus one Note: line" "$(printf '/ship-run 12\nNote: Look at the logs first.')" \
  "$(L 12 --note "Look at the logs first." | jq -r .args.message)"
# The fleet's waivers and the ledger's rulings both exist here, and none of them
# reaches the launch message.
bash "$s/ledger.sh" --ledger "$led" ruling "Scoped ruling text." --repo "$repo" >/dev/null
bash "$s/ledger.sh" --ledger "$led" ruling "deny nothing" --allow "git push to the branch" >/dev/null
# Ship's SKILL.md carries the waiting line, so only a triage message holds it.
for t in "12 ready-for-agent 0" "11 needs-triage 1"; do
  set -- $t; issue "$1" "Another one" "$2"
  msg=$(L "$1" --note "Only this." | jq -r .args.message)
  check "a $2 message carries no waiver, ruling, shared-machine, merge allowance, branch, last-message or merge line" 0 \
    "$(grep -ciE 'waiver|Codex answers|ruling|Scoped ruling|git push|share this machine|pkill|flock|Merge allowance|worktree you start in|branch it holds|last message|merge\.sh' <<<"$msg")"
  check "a $2 message holds the waiting line $3 time(s)" "$3" "$(grep -c 'Waiting on my own' <<<"$msg")"
done

# --- the flags place and route take pass through -------------------------------------
sa_load 9 12288
sa_ssh box.lan 255 "" "ssh: connect to host box.lan port 22: Connection refused"
out=$(L 7); rc=$?
check_rc "own machine over its load limit and the other's probe over ssh failing: no launch, exit 1" 1 "$rc"
check "the answer is waiting, the linked machine skipped as having no reading" '{"launch":false,"reason":"waiting","outcome":"skipped:no-reading"}' \
  "$(jq -c '{launch, reason, outcome: .detail.considered[1].outcome}' <<<"$out")"
rm -f "$SA_FAKE/ssh/box.lan.rc" "$SA_FAKE/ssh/box.lan.err"; : > "$SA_FAKE/ssh-calls"
out=$(L 7 --account alice)
check "with the probe answering it launches on the linked machine, carrying the environment id" '["env-box","box"]' \
  "$(jq -c '[.args.environmentId, .record.machine]' <<<"$out")"
check "its load and free RAM were read over ssh with probe.sh" 1 "$(grep -c $'^box.lan\tbash -s -- --json$' "$SA_FAKE/ssh-calls")"
check "a named instance the quota read lacks is no_instance" no_instance "$(L 7 --instance ghost | jq -r .reason)"
sa_load 0.5 12288
check "a gh login no machine holds is waiting, with the machines considered" '["waiting",2]' "$(L 7 --account nobody | jq -c '[.reason, (.detail.considered | length)]')"

# --- each reason it does not launch, with no argument object ---------------------------
reset
issue 8 "A ticket with no owner skill" needs-info
out=$(L 8); rc=$?
check "no owner skill: exit 1, the reason and the labels" '{"launch":false,"reason":"no_owner_skill","detail":["needs-info"]}' "$(jq -c '{launch, reason, detail}' <<<"$out")"
check_rc "it exits 1" 1 "$rc"
check "and it posted no claim" 0 "$(grep -c -- '-X POST' "$SA_FAKE/calls")"

issue 9 "Held elsewhere" ready-for-agent M
sa_route "repos/$repo/issues/9/comments" "$(jq -cn '[{id: 5, created_at: "2099-01-01T00:00:00Z", user: {login: "octo"}, body: "<!-- super-agent-claim machine=other thread=th-o -->\nClaimed."}]')"
out=$(L 9)
check "a fresh claim of another machine is claimed" '{"launch":false,"reason":"claimed","machine":"other"}' "$(jq -c '{launch, reason, machine: .detail.machine}' <<<"$out")"
check "and no argument object is printed" false "$(jq 'has("args")' <<<"$out")"
sa_route "repos/$repo/issues/9/comments" "$(jq -cn '[{id: 5, created_at: "2026-10-01T11:00:00Z", user: {login: "octo"}, body: "<!-- super-agent-claim machine=other thread=th-o -->\nClaimed."}]')"
check "a claim past the stale window is stale" stale "$(L 9 | jq -r .reason)"

issue 12 "Owner decides" ready-for-agent S
# a week half gone with 30% left: behind pace, so the raise is the owner's
export SA_NOW=1800000000
quota_with 0.3 ok $((SA_NOW + 302400))
out=$(L 12 --raise 1)
check "a raise the quota cannot afford asks, with the wanted tier and no argument object" '{"launch":false,"reason":"ask","wanted":"claude-opus-5-5","tier":"claude-sonnet-5-5","args":false}' \
  "$(jq -c '{launch, reason, wanted: .detail.wanted.model, tier: .detail.tier.model, args: has("args")}' <<<"$out")"
check "--wanted yes launches the wanted tier" '{"model":"claude-opus-5-5","effort":"medium"}' "$(L 12 --raise 1 --wanted yes | jq -c '{model: .args.modelSelection.model, effort: .args.modelSelection.options[0].value}')"
check "--wanted no launches the default tier" '{"model":"claude-sonnet-5-5","effort":"medium"}' "$(L 12 --raise 1 --wanted no | jq -c '{model: .args.modelSelection.model, effort: .args.modelSelection.options[0].value}')"
check "the ledger entry for it carries the tier launched" '{"model":"claude-opus-5-5","effort":"medium"}' "$(L 12 --raise 1 --wanted yes | jq -c '.record | {model, effort}')"
# the size's rung on claudeAgent, the raised Opus rung only on claudeB (behind): a yes launches on claudeB
jq -cn --argjson r $((SA_NOW + 302400)) '{providers: {
  claudeAgent: {driver: "claude", status: "available", auth: "ok", buckets: [{id: "week", window: "weekly", remaining: 0.9, resets_at: $r},
    {id: "week-opus", window: "weekly", remaining: 0, resets_at: $r}]},
  claudeB: {driver: "claude", status: "available", auth: "ok", buckets: [{id: "week", window: "weekly", remaining: 0.3, resets_at: $r}]}}}' > "$quota"
check "--wanted yes launches on the raised rung's own instance, and records it" 'claudeB claudeB claude-opus-5-5' \
  "$(L 12 --raise 1 --wanted yes | jq -r '"\(.args.modelSelection.instanceId) \(.record.instance_id) \(.args.modelSelection.model)"')"

unset SA_NOW
quota_with 0.8 failed
check "no instance able to launch is no_instance, with route's reason" no_instance "$(L 7 | jq -r .reason)"
echo stale > "$out_f"; L 7 --out "$out_f" >/dev/null
check "an answer that does not launch removes a stale --out file" absent "$([ -e "$out_f" ] && echo present || echo absent)"
quota_with 0.8

# --- the per-repo cap: a launch over it is a waiting row -----------------------------
bash "$s/ledger.sh" --ledger "$led" add --repo $repo --number 1 --thread t1 --worktree /w/1 --branch b1 --machine home --area a >/dev/null
bash "$s/ledger.sh" --ledger "$led" add --repo $repo --number 2 --thread t2 --worktree /w/2 --branch b2 --machine home --area b --kind triage >/dev/null
out=$(L 7 --area c); rc=$?
check_rc "with the repo's two open tickets (ship and triage) at its cap of 2 the launch exits 1" 1 "$rc"
check "it is waiting, the cap named in the reason" '{"reason":"waiting","why":"ship cap: 2 of 2 open tickets of acme/widgets"}' "$(jq -c '{reason, why: .detail.reason}' <<<"$out")"
check "a launch with no area, which overlaps both, still names the cap first" "ship cap: 2 of 2 open tickets of acme/widgets" "$(L 7 | jq -r .detail.reason)"
check "and the ledger holds the waiting row" 1 "$(bash "$s/ledger.sh" --ledger "$led" list | jq '[.waiting[] | select(.key == "acme/widgets#7")] | length')"
check "a settled ticket does not count against the cap" ok \
  "$(sa_stage "$led" "$repo#2" settled; L 7 --area c | jq -r 'if .launch then "ok" else .reason end')"

# --- record: the ledger entry and the baseline reconcile -------------------------------
reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
L 7 --area skills/widgets --out "$out_f" >/dev/null
sa_thread t-7 running 1 0 /wt/seven fix/add-a-frobnicator-to-the-7
sa_pr $repo fix/add-a-frobnicator-to-the-7 none
out=$(bash "$s/launch.sh" record --launch "$out_f" --thread t-7 --ledger "$led"); rc=$?
check_rc "record exits 0" 0 "$rc"
e=$(bash "$s/ledger.sh" --ledger "$led" get "$repo#7")
check "the entry holds the thread, the worktree read from T3 and the branch" '["t-7","/wt/seven","fix/add-a-frobnicator-to-the-7"]' "$(jq -c '[.thread, .worktree, .branch]' <<<"$e")"
check "the fleet's machine key, instance, kind and areas" '["home","claudeAgent","ship",["skills/widgets"]]' "$(jq -c '[.machine, .instance_id, .kind, .areas]' <<<"$e")"
check "the routed tier's model and effort, one spelling" '["claude-opus-5-5","high"]' "$(jq -c '[.model, .effort]' <<<"$e")"
check "the baseline reconcile ran: the entry is observed" '{"stage":"running","observed":true}' "$(jq -c '{stage, observed: (.observed != null)}' <<<"$e")"
check "the answer reports the reconcile" '{"checked":1,"errors":[]}' "$(jq -c .reconcile <<<"$out")"
out=$(bash "$s/launch.sh" record --launch "$out_f" --thread t-7 --ledger "$led"); rc=$?
check_rc "a second record of an open ticket exits 1" 1 "$rc"
check "and says it is already in the ledger" "$repo#7 is already in the ledger" "$(jq -r .error <<<"$out")"
check_rc "a launch answer that did not launch is no record, exit 2" 2 "$(echo '{"launch":false}' > "$tmp/no.json"; bash "$s/launch.sh" record --launch "$tmp/no.json" --thread t --ledger "$led" >/dev/null 2>&1; echo $?)"

# --- record never writes `local` for a remote machine, and reads its thread over SSH ------
reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
sa_load 9 12288
L 7 --out "$out_f" >/dev/null
check_rc "a remote thread its machine does not know, with no --worktree, exits 2" 2 "$(bash "$s/launch.sh" record --launch "$out_f" --thread t-r --ledger "$led" >/dev/null 2>&1; echo $?)"
sa_on_machine box.lan sa_thread t-r running 1 0 /wt/remote fix/add-a-frobnicator-to-the-7; sa_pr $repo fix/add-a-frobnicator-to-the-7 none
out=$(bash "$s/launch.sh" record --launch "$out_f" --thread t-r --ledger "$led"); rc=$?
check_rc "a thread its machine knows records" 0 "$rc"
check "the entry names the fleet's key, the environment and the worktree read over SSH, never local" '["box","env-box","/wt/remote"]' \
  "$(bash "$s/ledger.sh" --ledger "$led" get "$repo#7" | jq -c '[.machine, .environment_id, .worktree]')"
check "its baseline reconcile read the thread on its machine" '{"checked":1,"errors":[]}' "$(jq -c .reconcile <<<"$out")"
reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
sa_load 9 12288
L 7 --out "$out_f" >/dev/null
cp "$fleet" "$tmp/own-fleet.json"
sa_on_machine box.lan sa_thread t-r running 1 0 /wt/remote fix/add-a-frobnicator-to-the-7; sa_pr $repo fix/add-a-frobnicator-to-the-7 none
out=$(XDG_CONFIG_HOME=$tmp/none bash "$s/launch.sh" record --launch "$out_f" --thread t-r --ledger "$led" --fleet "$tmp/own-fleet.json"); rc=$?
check_rc "a launch from a fleet at another path records with that --fleet" 0 "$rc"
check "and both reads found the machine's ssh string there" '[{"checked":1,"errors":[]},"/wt/remote"]' "$(jq -c '[.reconcile, .entry.worktree]' <<<"$out")"

# --- a rethread: the stall ladder's rung 3 points the open entry at the new thread ----------
reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
L 7 --out "$out_f" >/dev/null
sa_thread t-7 running 1 0 /wt/seven fix/add-a-frobnicator-to-the-7; sa_pr $repo fix/add-a-frobnicator-to-the-7 none
bash "$s/launch.sh" record --launch "$out_f" --thread t-7 --ledger "$led" >/dev/null
sa_load 9 12288
out=$(L 7 --raise 1 --out "$out_f"); rc=$?
check "the open entry does not count against the repo or the cap for its own relaunch" '["env-box","claude-opus-5-5"]' "$(jq -c '[.args.environmentId, .args.modelSelection.model]' <<<"$out")"
out=$(bash "$s/launch.sh" record --launch "$out_f" --thread t-8 --worktree /wt/eight --ledger "$led" --rethread); rc=$?
check_rc "record --rethread exits 0" 0 "$rc"
check "the one entry now holds the new thread, machine, environment and tier, back at launched" '["t-8","box","env-box","claude-opus-5-5"]' \
  "$(bash "$s/ledger.sh" --ledger "$led" get "$repo#7" | jq -c '[.thread, .machine, .environment_id, .model]')"
check "and the ledger still has one entry" 1 "$(bash "$s/ledger.sh" --ledger "$led" list | jq '.entries | length')"

# --- end to end: launch, record, reconcile, status --------------------------------------
reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
out=$(L 7 --out "$out_f")
check "e2e: the launch answers" true "$(jq .launch <<<"$out")"
sa_thread t-7 running 1 0 /wt/seven fix/add-a-frobnicator-to-the-7
sa_pr $repo fix/add-a-frobnicator-to-the-7 none
recd=$(bash "$s/launch.sh" record --launch "$out_f" --thread t-7 --ledger "$led")
check "e2e: the record answers the launch's block, since its reconcile counts it posted" 1 "$(jq -r .status.block <<<"$recd" | grep -c 'Running (1): .*widgets#7.* running')"
sa_pr $repo fix/add-a-frobnicator-to-the-7 open
sa_thread t-7 idle 1 0 /wt/seven fix/add-a-frobnicator-to-the-7
rec=$(bash "$s/reconcile.sh" --ledger "$led")
check "e2e: the next reconcile finds the entry at rest with its PR open" '{"checked":1,"at_rest":1,"errors":0}' "$(jq -c '{checked, at_rest: (.at_rest | length), errors: (.errors | length)}' <<<"$rec")"
check "e2e: its status block lists it under Running" 1 "$(jq -r .status.block <<<"$rec" | grep -c 'Running (1): .*widgets#7')"

finish
