#!/usr/bin/env bash
# super-agent's `launch` refusals that need a launchable ticket: a --note holding
# a newline, a fleet whose merge_gate_ruler is neither owner nor super-agent, and a
# route that prints nothing. Each exits 2 with no argument object.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh

reset; issue 7 "widgets: add a frobnicator to the pipeline and more" ready-for-agent L bug
out=$(L 7 --note "$(printf 'Check A.\nThen B.')" 2>/dev/null); rc=$?
check "a --note holding a newline exits 2 naming the newline, never launching, so the message keeps one Note: line" "2 false 1" \
  "$rc $(jq -r 'has("args")' <<<"$out") $(jq -r .error <<<"$out" | grep -c "note holds a newline")"

# --- who rules on a merge-gate hold: a fleet value other than owner or super-agent is no launch ---
reset; issue 7 "widgets: add a frobnicator" ready-for-agent S
for v in owner super-agent; do
  jq --arg v "$v" '.merge_gate_ruler = $v' "$fleet" > "$tmp/ruler.json"
  check "a merge_gate_ruler of $v launches" true \
    "$(bash "$s/launch.sh" "$repo#7" --fleet "$tmp/ruler.json" --ledger "$led" --quota "$quota" --machine home --thread th-super --area x | jq .launch)"
done
for v in '"anyone"' 3; do
  jq --argjson v "$v" '.merge_gate_ruler = $v' "$fleet" > "$tmp/ruler.json"
  out=$(bash "$s/launch.sh" "$repo#7" --fleet "$tmp/ruler.json" --ledger "$led" --quota "$quota" --machine home --thread th-super --area x 2>/dev/null); rc=$?
  check "a merge_gate_ruler of $v exits 2 naming the field, never launching" "2 false 1" \
    "$rc $(jq -r 'has("args")' <<<"$out") $(jq -r .error <<<"$out" | grep -c merge_gate_ruler)"
done
reset; issue 7 "widgets: add a frobnicator" ready-for-agent S
rm -rf "$tmp/stub"; cp -r "$s" "$tmp/stub"; printf 'exit 0\n' > "$tmp/stub/route.sh"
out=$(bash "$tmp/stub/launch.sh" "$repo#7" --fleet "$fleet" --ledger "$led" --quota "$quota" --machine home --thread th-super --area x 2>&1); rc=$?
check "a route that prints nothing exits 2 with a named error, never launching" "2 false route gave no answer" "$rc $(jq -r 'has("args")' <<<"$out") $(jq -r .error <<<"$out")"

# --- --machine must be this machine's own fleet key (#1332) ----------------------
# `hostname` answers `home` here. A key from stale notes used to reach claim and place.
for m in box nosuch; do
  reset; issue 7 "widgets: add a frobnicator" ready-for-agent S
  out=$(bash "$s/launch.sh" "$repo#7" --fleet "$fleet" --ledger "$led" --quota "$quota" --machine "$m" --thread th-super --area x 2>/dev/null); rc=$?
  check "--machine $m on the machine named home exits 2 naming both, never launching" "2 false 1" \
    "$rc $(jq -r 'has("args")' <<<"$out") $(jq -r .error <<<"$out" | grep -c -- "--machine $m is not this machine (home)")"
  check "and it posts no claim and records nothing" "0 absent" \
    "$(cat "$SA_FAKE/calls" 2>/dev/null | grep -c POST) $([ -e "$led" ] && echo present || echo absent)"
done
reset; issue 7 "widgets: add a frobnicator" ready-for-agent S
jq '.machines.desk = (.machines.home + {hostname: "home"}) | del(.machines.home)' "$fleet" > "$tmp/named.json"
check "a key that is not the hostname launches when its entry records the hostname" "true desk" \
  "$(bash "$s/launch.sh" "$repo#7" --fleet "$tmp/named.json" --ledger "$led" --quota "$quota" --machine desk --thread th-super --area x | jq -r '"\(.launch) \(.record.machine)"')"
reset; issue 7 "widgets: add a frobnicator" ready-for-agent S
jq '.machines.home.hostname = "elsewhere"' "$fleet" > "$tmp/named.json"
out=$(bash "$s/launch.sh" "$repo#7" --fleet "$tmp/named.json" --ledger "$led" --quota "$quota" --machine home --thread th-super --area x 2>/dev/null); rc=$?
check_rc "a key whose entry records another hostname exits 2, even when the key is this hostname" 2 "$rc"
reset

# --- GitHub's open blocked_by edges hold a ship launch before its claim (#1444) -------
bl() { jq -cn --arg s "$2" --argjson n "$1" '{number: $n, state: $s, repository_url: "https://api.github.com/repos/acme/widgets"}'; }
reset; issue 7 "widgets: add a frobnicator" ready-for-agent S
sa_route "repos/$repo/issues/7/dependencies/blocked_by?per_page=100" "[$(bl 5 open),$(bl 4 closed)]"
out=$(L 7 --area x); rc=$?
check "a ticket with an open GitHub blocker exits 1 as waiting, naming only the open blocker" "1 waiting [\"acme/widgets#5\"]" \
  "$rc $(jq -r .reason <<<"$out") $(jq -c .detail.blockers <<<"$out")"
check "and it posts no claim, and the ledger holds the waiting row" "0 acme/widgets#7" \
  "$(grep -c -- '-X POST' "$SA_FAKE/calls") $(bash "$s/ledger.sh" --ledger "$led" list | jq -r '[.waiting[].key] | join(",")')"
check "even with --blocked-by flags passed, the GitHub edge still holds it" "waiting" \
  "$(L 7 --area x --blocked-by 3 | jq -r .reason)"
reset; issue 7 "widgets: add a frobnicator" ready-for-agent S
sa_route "repos/$repo/issues/7/dependencies/blocked_by?per_page=100" "[$(bl 4 closed)]"
check "a ticket whose only blocker is closed launches" true "$(L 7 --area x | jq .launch)"
reset; issue 7 "widgets: add a frobnicator" ready-for-agent S
sa_route "repos/$repo/issues/7/dependencies/blocked_by?per_page=100" "[]"
sa_gh_fail dependencies/blocked_by 1
out=$(L 7 --area x 2>/dev/null); rc=$?
check "a failed blocked_by read exits 2 naming the blockers, never launching, with no claim posted" "2 false 1 0" \
  "$rc $(jq -r 'has("args")' <<<"$out") $(jq -r .error <<<"$out" | grep -c "cannot read acme/widgets#7's blockers") $(grep -c -- '-X POST' "$SA_FAKE/calls")"
rm -f "$SA_FAKE/gh-fail"
sa_route "repos/$repo/issues/7/dependencies/blocked_by?per_page=100" "[]"
reset

finish
