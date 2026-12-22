#!/usr/bin/env bash
# scripts/live-run-ship.sh's compaction path, over the stub tools of
# tests/live-run-lib.sh: the cut, the /compact and the continued run, the
# failures of each, and the wall clock over the whole process. Split from
# tests/live-run-paths.test.sh, since each cut holds its stub for a second.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/live-run-lib.sh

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

finish
