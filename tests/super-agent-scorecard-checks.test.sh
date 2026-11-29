#!/usr/bin/env bash
# super-agent's `scorecard` row for the recurring checks (#1390): the day's fires
# and missed fires counted from `checks.jsonl`, and a `Recurring check:` wake
# counted as its own cause, never the owner's.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh

export HOME=$tmp/home CLAUDE_CONFIG_DIR='' T3CODE_THREAD_ID=''
day=2026-11-19
dir=$(dirname "$led")
R() { bash "$s/scorecard.sh" row --ledger "$led" "$@"; }
u() { jq -cn --arg ts "$1" --arg t "$2" '{type: "user", timestamp: $ts, message: {role: "user", content: $t}}'; }
a() { jq -cn --arg ts "$1" --arg id "$2" '{type: "assistant", timestamp: $ts,
  message: {id: $id, model: "claude-x", usage: {input_tokens: 1, output_tokens: 1}, content: [{type: "text", text: "Told the owner."}]}}'; }

# a recurring check's wake line is its own cause, never the owner's
{ u "${day}T15:00:00Z" "Recurring check: check:disk crossed above 90: 95"
  a "${day}T15:00:05Z" m9; } > "$tmp/rc.jsonl"
check "wakes: a Recurring check: line is the recurring check cause" '{"recurring check":1}' \
  "$(R --day "$day" --transcript "$tmp/rc.jsonl" --version 9.9.9 | jq -c .row.wakes.by_cause)"
check "checks: null with no recurring-check log" null "$(R --day "$day" --transcript "$tmp/rc.jsonl" --version 9.9.9 | jq -c .row.checks)"

# --- the recurring checks' log: fires, and missed fires (a missed run or an unsent fire) ---
{ printf '{"at":"%sT08:00:00Z","event":"fire","key":"check:a","reasons":["changed: 2"],"sent":true}\n' "$day"
  printf '{"at":"%sT08:05:00Z","event":"fire","key":"check:a","reasons":["changed: 3"],"sent":false}\n' "$day"
  printf '{"at":"%sT09:00:00Z","event":"missed","key":"check:b","minutes":30}\n' "$day"
  printf '{"at":"%sT09:00:00Z","event":"fire","key":"check:b","reasons":["missed a run: last ran 30 minutes ago"],"sent":false}\n' "$day"
  printf '{"at":"%sT10:00:00Z","event":"missed","key":"check:c","minutes":40}\n' "$day"
  printf '{"at":"%sT10:00:00Z","event":"fire","key":"check:c","reasons":["changed"],"sent":false}\n' "$day"
  printf '{"at":"2026-11-18T09:00:00Z","event":"missed","key":"check:b","minutes":30}\n'; } > "$dir/checks.jsonl"
out=$(R --day "$day" --transcript "$tmp/rc.jsonl" --version 9.9.9)
check "checks: the day's fires, and its missed runs plus unsent fires, a missed run sent unsent counted once by key and time" '{"fires":4,"missed":3}' "$(jq -c .row.checks <<<"$out")"
rm -f "$dir/checks.jsonl"

finish
