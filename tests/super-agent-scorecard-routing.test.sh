#!/usr/bin/env bash
# super-agent's `scorecard row`, its `routing` count: the day's launches by the
# super agent and those whose route was not recorded, from a hand-built ledger and
# archive (the rest of the row: super-agent-scorecard.test.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh

export HOME=$tmp/home CLAUDE_CONFIG_DIR='' T3CODE_THREAD_ID=''
day=2026-11-19
R() { bash "$s/scorecard.sh" row --ledger "$led" "$@"; }
for n in 8 7 10; do bash "$s/ledger.sh" --ledger "$led" add --repo "$repo" --number $n --thread th-$n --worktree /wt/$n --branch b-$n >/dev/null; done
jq '.entries["acme/widgets#7"].launched_at = "2026-11-18T09:00:00Z"
  | .entries["acme/widgets#8"].launched_at = "2026-11-19T08:00:00Z"
  | .entries["acme/widgets#10"].launched_at = "2026-11-20T08:00:00Z"' "$led" > "$tmp/l" && mv "$tmp/l" "$led"

# --- routing: the day's launches by the super agent, and those with no recorded route ---------------
ent() { jq -cn --arg at "$1" --arg r "$2" --argjson a "$3" '{stage: "launched", launched_at: $at, adopted: $a} + (if $r == "" then {} else {routed: $r} end)'; }
jq --argjson routed "$(ent "${day}T09:00:00Z" route false)" --argjson owner "$(ent "${day}T09:30:00Z" owner false)" \
   --argjson none "$(ent "${day}T23:59:59Z" "" false)" --argjson adopted "$(ent "${day}T10:00:00Z" "" true)" \
   --argjson other "$(ent "${day}T11:00:00Z" guess false)" \
  '.entries["acme/widgets#11"] = $routed | .entries["acme/widgets#12"] = $owner | .entries["acme/widgets#13"] = $none
   | .entries["acme/widgets#14"] = $adopted | .entries["acme/widgets#16"] = $other' "$led" > "$tmp/l" && cp "$tmp/l" "$led"
printf '%s\n' "$(jq -cn --arg k acme/widgets#15 --arg at "${day}T00:00:00Z" '{key: $k, stage: "settled", launched_at: $at, settled_at: $at}')" >> "$led.archive.jsonl"
check "routing: launches the day by the super agent (ledger and archive), unrouted those whose route is neither route nor owner; an adopted entry and other days are left out" \
  '{"launches":6,"unrouted":4}' "$(R --day "$day" --transcript /dev/null --version 9.9.9 | jq -c .row.routing)"
check "a day with no launches counts none" '{"launches":0,"unrouted":0}' "$(R --day 2026-11-01 --transcript /dev/null --version 9.9.9 | jq -c .row.routing)"

finish
