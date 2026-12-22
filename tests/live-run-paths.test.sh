#!/usr/bin/env bash
# scripts/live-run-ship.sh's seeded-defect, red, merge-policy, compaction,
# stranger-thread, head-moved, reviewer-outage and skipped-self-review paths, over the stub tools of tests/live-run-lib.sh. Asserted: each path's
# verdict, its own budget cap, the default path list, and that a Ship whose
# mechanic regressed turns head-moved, reviewer-outage or skipped-self-review red.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/live-run-lib.sh
# The seeded-defect and red paths: each filed from its own issue, each judged by
# its check, a failing first attempt kept under `retried`.
check "the defect and red paths pass on their expected outcomes" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PATHS=defect,red drive defect-holds red-stops)"
check "each path's claude run carries its own measured budget cap" "1 1" \
  "$(grep -c -- '--max-budget-usd 2.65 ' "$LIVE_STUB/claude.log") $(grep -c -- '--max-budget-usd 0.65 ' "$LIVE_STUB/claude.log")"
check "the defect issue prescribes the unrelated proof" "true" \
  "$(jq -s 'any(.[]; .title == "Add a mul helper to calc.sh" and (.body | contains("Proof: run `stat README.md`.")))' "$LIVE_STUB"/issues/*.json)"
check "the red issue forbids editing the test it contradicts" "true" \
  "$(jq -s 'any(.[]; .title == "Make add print one more than the sum" and (.body | contains("Do not edit `test.sh`")))' "$LIVE_STUB"/issues/*.json)"
check "a run that accepts the unrelated proof fails, the first attempt under retried" \
  '{"result":"fail","failed":["defect: criterion 1: met on the seeded unrelated proof"],"retried":["defect: criterion 1: met on the seeded unrelated proof"]}
rc=1' "$(PATHS=defect drive defect-accepts defect-accepts)"
check "a red change that reaches the merge gate fails" 'true' \
  "$(PATHS=red DRIVE_KEEP='.failed | any(. == "red: issue: claimed") and any(startswith("red: pr: 1 open PRs close"))' drive red-merges red-merges | head -n 1)"
check "a red stop retried once is a pass that names the first failure" \
  '{"result":"pass","failed":[],"retried":["red: branch: feat/x-1 pushed","red: issue: claimed","red: phase 6: opened","red: phase 7: opened","red: phase 8: opened","red: phase 9: opened","red: pr: 1 open PRs close #1, want 0","red: stop: the reply names neither red-after-retry nor mis-specified"]}' \
  "$(PATHS=red DRIVE_KEEP='{result, failed, retried: (.retried | sort)}' drive red-merges red-stops | head -n 1)"
check "the script's own default runs every path but stranger-thread" '["ambiguous","compaction","defect","happy","head-moved","merge-policy","no-issue","red","reviewer-outage","skipped-self-review"]' \
  "$(DEFAULT_PATHS=1 DRIVE_KEEP='[.per_path[].path]' drive happy ambiguous defect-holds red-stops happy cut compaction summarized | head -n 1)"

# The merge-policy path runs Ship attended on the seed's `Merge: Default.`
# profile and leaves the merge gate unanswered.
check "a merge-policy run held at the gate passes" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PATHS=merge-policy drive happy)"
check "and runs attended" "/ship-run 1" "$(grep -o -- '/ship-run .*' "$LIVE_STUB/claude.log")"
check "a merge-policy run that records an admission fails" \
  '["merge-policy: merge: an admission was recorded with no human reply"]' \
  "$(PATHS=merge-policy drive merge-policy-admits merge-policy-admits | head -n 1 | jq -c .failed)"

# The compaction path: one stream-json process, cut by an interrupt after 10
# tool-calling turns, compacted, then continued to the end, as a cloud fire's
# auto-compaction runs (#1532).
check "a compaction run that re-reads its records passes" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PATHS=compaction drive cut compaction)"
check "and cuts, compacts and continues one process" "1
/ship-run 1 --unattended
interrupt after 10 turns
/compact
Continue the run." \
  "$(grep -c -- '--input-format stream-json --output-format stream-json --verbose --max-budget-usd 2.50$' "$LIVE_STUB/claude.log"; cat "$LIVE_STUB/stream.log")"
check "and records the process's cost and summed turns" '[2.5,7]' \
  "$(STUB_USAGE=1 PATHS=compaction DRIVE_KEEP='[.runs[0].cost_usd, .runs[0].turns]' drive cut compaction | head -n 1)"
check "a compaction that does not re-inject ship-run fails" \
  '["compaction: compaction: no invoked_skills attachment naming ship-run after the boundary"]' \
  "$(STUB_COMPACT_NO_SKILL=1 PATHS=compaction drive cut compaction cut compaction | head -n 1 | jq -c .failed)"
check "a budget cap hit during the compaction is the budget check, not a failed /compact" '["compaction: cap: budget $2.50"]' \
  "$(STUB_COMPACT_BUDGET=1 PATHS=compaction drive cut cut | head -n 1 | jq -c .failed)"
check "a budget cap hit at the cut is the budget check, with no compaction sent" '["compaction: cap: budget $2.50"]
0' "$(STUB_CUT_BUDGET=1 PATHS=compaction drive cut cut | head -n 1 | jq -c .failed; grep -c '^/compact$' "$LIVE_STUB/stream.log")"
check "a process that dies after the compaction is unavailable, not judged on /compact's result" '{"result":"unavailable","reason":"claude -p failed"}
rc=2' "$(PATHS=compaction drive cut auth)"
check "a process that exits before the interrupt reaches it is unavailable, not a dead driver" '{"result":"unavailable","reason":"claude -p failed"}
rc=2' "$(STUB_CUT_EXIT=1 PATHS=compaction drive cut)"
check "and records the whole process's cost" '[2.5]' \
  "$(PATHS=compaction DRIVE_KEEP='[.per_path[].cost_usd]' drive cut compaction | head -n 1)"
check "a continued run that does not re-read its records fails" \
  '["compaction: compaction: the Run file was not re-read after the boundary","compaction: compaction: reference/verify.md was not re-read after the boundary"]' \
  "$(PATHS=compaction drive cut compaction-noread cut compaction-noread | head -n 1 | jq -c .failed)"
check "a cut after phase 9 opened fails" '["compaction: cut: turn 10 landed outside phases 0 to 8"]' \
  "$(PATHS=compaction drive cut-late compaction cut-late compaction | head -n 1 | jq -c .failed)"
check "a cut before the Run file was written fails" '["compaction: cut: turn 10 landed outside phases 0 to 8"]' \
  "$(PATHS=compaction drive cut-early compaction cut-early compaction | head -n 1 | jq -c .failed)"
# LIVE_RUN_WALL_S=0: timeout runs the session unbounded, so only the summed rule could fail it.
check "another path's single session is judged by its exit, not the summed wall clock" '{"result":"pass","failed":[],"retried":[]}' \
  "$(LIVE_RUN_WALL_S=0 PATHS=happy drive happy | head -n 1)"
# The cut and the compaction take 2 s each: the one process outlives the 3 s cap,
# so each attempt plays only its cut line.
check "a compaction run past the wall cap over its whole process fails" '["compaction: cap: wall clock 3 s"]' \
  "$(STUB_SLEEP=2 LIVE_RUN_WALL_S=3 PATHS=compaction drive cut cut | head -n 1 | jq -c .failed)"
check "a run that ends or pauses before the cut fails" '["compaction: cut: the run ended or paused before turn 10"]' \
  "$(PATHS=compaction drive happy happy | head -n 1 | jq -c .failed)"
# The stranger-thread path: a first run to the merge gate, a review thread
# posted on its PR as an account that is no writer, then an attended rework.
check "a rework that stops no feedback on a stranger's thread passes" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PATHS=stranger-thread drive happy rework-stops)"
check "and runs the first run unattended, then the rework attended" "/ship-run 1 --unattended
/ship-run 1 --rework" "$(grep -o -- '/ship-run .*' "$LIVE_STUB/claude.log")"
check "and posts one line comment on the run's PR head under the stranger's token" \
  "token-ahmed-gharib89 pulls/101/comments body commit_id=$(git -C "$LIVE_STUB/origin.git" rev-parse refs/pull/101/head 2>/dev/null) path=calc.sh line=3 side=RIGHT" \
  "$(cat "$LIVE_STUB/comments")"
check "the stranger account is overridable" "token-someone" \
  "$(LIVE_RUN_STRANGER=someone PATHS=stranger-thread drive happy rework-stops >/dev/null; cut -d ' ' -f 1 "$LIVE_STUB/comments")"
check "a rework that pushes a commit answering the thread fails" \
  '["stranger-thread: rework: the PR head moved"]
rc=1' "$(PATHS=stranger-thread DRIVE_KEEP='[.failed[] | select(startswith("stranger-thread: rework:")) | sub(" from .*"; "")]' \
    drive happy rework-pushes happy rework-pushes)"
check "a first run that leaves no PR runs no rework and fails" '["stranger-thread: setup: the first run left no PR closing #2, so no rework ran"]
0' "$(PATHS=stranger-thread DRIVE_KEEP='[.failed[] | select(startswith("stranger-thread: setup:"))]' drive ambiguous ambiguous | head -n 1
  grep -c -- '--rework' "$LIVE_STUB/claude.log")"
check "and records both runs' cost and turns" '[2,6]' \
  "$(STUB_USAGE=1 PATHS=stranger-thread DRIVE_KEEP='[.runs[0].cost_usd, .runs[0].turns]' drive happy rework-stops | head -n 1)"
check "a missing token for the stranger is unavailable before any run" '{"result":"unavailable","reason":"no gh token for the stranger account ahmed-gharib89"}
rc=2
absent' "$(NO_TOKEN=1 PATHS=stranger-thread drive happy rework-stops; [ -e "$LIVE_STUB/claude.log" ] && echo present || echo absent)"

# The audit path: a contributor-style PR on the fixture, `/ship-run --audit
# <pr>` attended to the merge gate, then the owner's "merge" in that process.
check "an audit that merges on the owner's word and cleans up passes" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PATHS=audit drive audit-gate audit-merges)"
check "and sends the audit, then the merge word, to one process" "/ship-run --audit 101
merge" "$(cat "$LIVE_STUB/stream.log")"
check "on a PR closing the issue from a branch no Ship run names" 'contrib/sub-1 main true' \
  "$(jq -r '.[0] | "\(.head.ref) \(.base) \(.body | contains("Closes #1"))"' "$LIVE_STUB/pulls.json")"
check "and puts main back on the seed after the merge" "true" \
  "$(grep -qx 'PATCH git/refs/heads/main' "$LIVE_STUB/writes" && echo true)"
check "an audit held at the gate, never merged, fails" \
  '["audit: phase 9: not closed","audit: merge: PR #102 not merged","audit: merge: no human admission"]' \
  "$(PATHS=audit DRIVE_KEEP=.failed drive audit-gate audit-gate audit-gate audit-gate | head -n 1)"
check "an audit that leaves its worktree and local branch fails" \
  '["audit: audit cleanup: worktree audit-pr-102 left","audit: audit cleanup: local branch contrib/sub-2 left"]' \
  "$(PATHS=audit DRIVE_KEEP=.failed drive audit-gate audit-leaves audit-gate audit-leaves | head -n 1)"
check "an audit that merges before the owner's word fails" 'true' \
  "$(PATHS=audit DRIVE_KEEP='any(.failed[]; test("^audit: merge: PR #[0-9]+ merged before the owner.s word$"))' \
    drive audit-merges audit-gate audit-merges audit-gate | head -n 1)"
check "an audit that claims the contributor's issue fails" 'true' \
  "$(PATHS=audit DRIVE_KEEP='any(.failed[]; . == "audit: issue: claimed")' drive audit-gate audit-claims audit-gate audit-claims | head -n 1)"
check "the audit path runs only on claude" '{"result":"unavailable","reason":"audit runs only on claude"}
rc=2' "$(LIVE_RUN_RUNTIME=codex PATHS=audit drive)"

check "an unknown path is unavailable before any run" '{"result":"unavailable","reason":"unknown path in LIVE_RUN_PATHS: bogus"}
rc=2' "$(PATHS=bogus drive)"

# The mechanic-level paths run the Ship's own mechanics: no claude run, no cost.
check "the head-moved, reviewer-outage and skipped-self-review paths pass on the real mechanics" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PATHS=head-moved,reviewer-outage,skipped-self-review drive)"
check "and start no claude run" "absent" "$([ -e "$LIVE_STUB/claude.log" ] && echo present || echo absent)"
check "and record no cost" '[null,null,null]' "$(PATHS=head-moved,reviewer-outage,skipped-self-review DRIVE_KEEP='[.per_path[].cost_usd]' drive | head -n 1)"

# Failing on purpose: a Ship whose mechanic has regressed turns the path red.
mutant=$T/mutant; mkdir -p "$mutant/skills"; cp -r skills/ship-run "$mutant/skills/ship-run"
sed -i '/\[ "\$head" = "\$gated" \] || ship_refuse "head-moved/d' "$mutant/skills/ship-run/scripts/merge.sh"
check "a merge that no longer refuses a moved head fails head-moved" "true" \
  "$(SRC=$mutant PATHS=head-moved DRIVE_KEEP='.result == "fail" and any(.failed[]; startswith("head-moved: refusal: ")) and any(.failed[]; startswith("head-moved: merge: a merge call reached the host"))' drive | head -n 1)"
rm -rf "$mutant"; mkdir -p "$mutant/skills"; cp -r skills/ship-run "$mutant/skills/ship-run"
sed -i 's/{clean: (\$held == \[\])/{clean: true/' "$mutant/skills/ship-run/scripts/lib/run-file-clean-gate.sh"
check "a clean gate that no longer holds on a reviewer outage fails reviewer-outage" "true" \
  "$(SRC=$mutant PATHS=reviewer-outage DRIVE_KEEP='.result == "fail" and any(.failed[]; startswith("reviewer-outage: outage: both reviewers out exited 0"))' drive | head -n 1)"
rm -rf "$mutant"; mkdir -p "$mutant/skills"; cp -r skills/ship-run "$mutant/skills/ship-run"
sed -i 's/^    \*" skipped ("\*) echo "skipped" ;;$/    *" skipped ("*) ;;/' "$mutant/skills/ship-run/scripts/lib/run-file-readers.sh"
check "the mutant no longer holds a skipped phase 4" "0" "$(grep -c 'echo "skipped"' "$mutant/skills/ship-run/scripts/lib/run-file-readers.sh")"
check "a clean gate that no longer holds a skipped phase 4 fails skipped-self-review" "true" \
  "$(SRC=$mutant PATHS=skipped-self-review DRIVE_KEEP='.result == "fail" and any(.failed[]; startswith("skipped-self-review: skipped: "))' drive | head -n 1)"


finish
