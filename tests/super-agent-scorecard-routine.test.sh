#!/usr/bin/env bash
# super-agent's `scorecard` on routine wakes (#1399): a watcher, backstop or wake timer
# wake is routine; the wake command's answer in the transcript says whether the wake
# changed anything (it removed or launched, or its text is a status block) and whether
# it left a verify or escalate row; the row counts the median calls of routine wakes
# with neither, and the share of routine wakes, and of their weighted spend, that
# changed nothing.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
source tests/super-agent-scorecard-lib.sh

bash "$s/ledger.sh" --ledger "$led" add --repo acme/widgets --number 7 --thread th-7 --worktree /wt/7 --branch b-7 >/dev/null

# wres <ts> <answer>: a tool result holding a wake command's answer, its JSON line then its text
wres() { jq -cn --arg ts "$1" --arg c "$2" '{type: "user", timestamp: $ts, message: {role: "user", content: [{type: "tool_result", content: [{type: "text", text: $c}]}]}}'; }
wk() { printf '%s\n%s' "$(jq -cn --argjson r "$1" --argjson j "$2" '{watcher: {running: true}, acted: {removed: $r, launched: []}, changed: ($j != null), end_turn: ($j == null), summary: $j}')" "$3"; }
{ u "${day}T15:00:00Z" "Watcher: run-finished on acme/widgets#7. Run the wake command."
  a "${day}T15:00:05Z" w1 "$(use 1 0 1)" "[$(bash_call "bash skills/super-agent/scripts/wake.sh --ledger l")]"
  wres "${day}T15:00:06Z" "$(wk '["acme/widgets#3"]' null 'No change: 1 running')"
  a "${day}T15:00:07Z" w2 "$(use 1 0 1)" "[$(txt "No change: 1 running")]"
  u "${day}T16:00:00Z" "Wake timer: no watcher is running. Run the wake command."
  a "${day}T16:00:05Z" w3 "$(use 1 0 1)" "[$(bash_call "bash skills/super-agent/scripts/wake.sh --ledger l")]"
  wres "${day}T16:00:06Z" "$(wk '[]' null 'No change: 1 running')"
  a "${day}T16:00:07Z" w4 "$(use 1 0 1)" "[$(txt "No change: 1 running")]"
  u "${day}T17:00:00Z" "Backstop: run scripts/wake.sh and follow SKILL.md step 4"
  a "${day}T17:00:05Z" w5 "$(use 1 0 1)" "[$(bash_call "bash skills/super-agent/scripts/wake.sh --ledger l")]"
  wres "${day}T17:00:06Z" "$(wk '[]' '{"verify":[{"key":"acme/widgets#7"}],"escalate":[]}' '**Merged** widgets#7')"
  a "${day}T17:00:07Z" w6 "$(use 1 0 1)" "[$(txt "checked")]"
  a "${day}T17:00:08Z" w7 "$(use 1 0 1)" "[$(txt "done")]"; } > "$tmp/t5.jsonl"
out=$(R --day "$day" --transcript "$tmp/t5.jsonl" --version 9.9.9 | jq -c .row.wakes)
check "a Watcher: line is a watcher wake, and the wake timer and backstop are routine too" \
  '{"backstop":1,"wake timer":1,"watcher":1} 3' "$(jq -c .by_cause <<<"$out") $(jq .routine.count <<<"$out")"
check "a wake command that removed a worktree changed something; one that found nothing did not" \
  '1 {"wake timer":1}' "$(jq -c '"\(.changed_nothing) \(.changed_nothing_by_cause)"' -r <<<"$out")"
check "the median calls count only routine wakes with no verify or escalate row" 2 "$(jq .routine.median_api <<<"$out")"
check "and the changed-nothing share is of routine wakes, by count and by weighted spend" "0.33 0.29" \
  "$(jq -r '"\(.routine.changed_nothing_share) \(.routine.changed_nothing_spend_share)"' <<<"$out")"

finish
