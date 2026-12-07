#!/usr/bin/env bash
# super-agent's `scorecard row`, its `second_view` count (#1393): the trial views the table holds
# by that day's end and, per section, how many points the owner took per view, from a
# hand-written `second-views.jsonl` beside the ledger (the rest of the row:
# super-agent-scorecard.test.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp/home CLAUDE_CONFIG_DIR='' T3CODE_THREAD_ID='' XDG_CONFIG_HOME=$tmp/config
s=skills/super-agent/scripts
led=$tmp/state/ledger.json
table=$tmp/state/second-views.jsonl
mkdir -p "$tmp/state"
R() { bash "$s/scorecard.sh" row --ledger "$led" --day "$1" --transcript /dev/null --version 9.9.9 | jq -c .row.second_view; }
view() { jq -cn --arg at "$1" --argjson n "$2" --argjson t "$3" '{at: $at, event: "view", view: $n, key: "k\($n)", trial: $t}'; }
taken() { jq -cn --arg at "$1" --argjson n "$2" --arg s "$3" '{at: $at, event: "taken", view: $n, point: "X1", section: $s}'; }

check "with no table every count is null" '{"views":0,"taken_per_view":{"shared":null,"only_A":null,"only_B":null,"disagree":null}}' "$(R 2026-11-19)"
{ view 2026-11-10T09:00:00Z 1 true; view 2026-11-11T09:00:00Z 2 true; view 2026-11-12T09:00:00Z 3 false; view 2026-11-19T10:00:00Z 4 true
  taken 2026-11-10T10:00:00Z 1 only_B; taken 2026-11-10T10:01:00Z 1 only_B; taken 2026-11-11T10:00:00Z 2 shared
  taken 2026-11-12T10:00:00Z 3 shared; taken 2026-11-19T11:00:00Z 4 only_A; taken 2026-11-21T11:00:00Z 1 disagree; } > "$table"
check "views are the trial views of that day's end, a taken point counts per section over them, to two decimals" \
  '{"views":3,"taken_per_view":{"shared":0.33,"only_A":0.33,"only_B":0.67,"disagree":0}}' "$(R 2026-11-19)"
check "a view and a take after the day are left out" '{"views":2,"taken_per_view":{"shared":0.5,"only_A":0,"only_B":1,"disagree":0}}' "$(R 2026-11-18)"
check "a day before any view counts none" '{"views":0,"taken_per_view":{"shared":null,"only_A":null,"only_B":null,"disagree":null}}' "$(R 2026-11-01)"
printf 'not json\n' >> "$table"
bash "$s/scorecard.sh" row --ledger "$led" --day 2026-11-19 --transcript /dev/null --version 9.9.9 >/dev/null 2>&1; rc=$?
check_rc "a table that is no JSON lines exits 2" 2 "$rc"

finish
