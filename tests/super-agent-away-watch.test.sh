#!/usr/bin/env bash
# super-agent's `watch` while the owner is away or in off hours (#1397): it wakes at once
# only for a blocking need or an action something waits on (a permission hold, a gate to
# judge, a stall to nudge), holds every other change, and wakes with `held` once --hold
# seconds pass or the owner is present again. The clock is pinned (Mon 22:00 UTC, off hours;
# Mon 14:00 for an away typed in work hours).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-watch-lib.sh

export TZ=UTC SA_NOW
SA_NOW=$(date -d "2026-11-23 22:00" +%s)
rm -f "$tmp/posture.json" # off hours, no posture file
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }

help=$(bash "$s/watch.sh" --help)
check "--help names the held event" 1 "$(grep -c 'event: "held"' <<<"$help")"
check "and the --hold flag" ok "$(grep -q -e '--hold <s>' <<<"$help" && echo ok)"
check "--hold takes a number" 2 "$(bash "$s/watch.sh" --ledger "$led" --hold x >/dev/null 2>&1; echo $?)"

# --- an action something waits on wakes at once ---------------------------------------
fixture
sa_thread t-6 running 1 1 /wt/6 feat/x-6
check "off hours: a permission hold wakes at once" "$repo#6 pending-approval" "$(event "$(W --timeout 5)")"

# a stall to nudge: below the cap it moves no row, so while present it is quiet
old=2020-01-01T00:00:00Z
fixture
sa_thread t-5 idle 1 0 /wt/5 feat/x-5
for n in 5 6; do sa_issue $repo "$n" open; done
bash "$s/reconcile.sh" --ledger "$led" >/dev/null
L set "$repo#5" rest_since "\"$old\"" >/dev/null
check "off hours: a stall to nudge wakes at once" "$repo#5 stall-window" "$(event "$(W --timeout 5 --stall-window 60)")"

# --- a change that moves no urgent row is held ------------------------------------------
fixture
sa_pr $repo feat/x-5 merged
sa_thread t-5 idle 1 0 /wt/5 feat/x-5
for n in 5 6; do sa_issue $repo "$n" open; done
out=$(W --timeout 3)
check "off hours: a merge is held, the watcher keeps running to its timeout" "null timeout" "$(event "$out")"
fixture
sa_pr $repo feat/x-5 merged
sa_thread t-5 idle 1 0 /wt/5 feat/x-5
for n in 5 6; do sa_issue $repo "$n" open; done
out=$(W --timeout 30 --hold 1)
check "and with --hold 1 it wakes held" "null held" "$(event "$out")"
check "naming when the first change was held" "2026-11-23T22:00:00Z" "$(jq -r .since <<<"$out")"

# the owner back in the meantime ends the hold at once
fixture
sa_pr $repo feat/x-5 merged
sa_thread t-5 idle 1 0 /wt/5 feat/x-5
for n in 5 6; do sa_issue $repo "$n" open; done
printf 'printf "{\\"present_until\\": 9999999999}" > "%s/posture.json"\n' "$tmp" > "$SA_FAKE/on-sleep"
out=$(W --timeout 30)
check "a held change wakes at once when the posture reads present again" "null held" "$(event "$out")"
rm -f "$SA_FAKE/on-sleep" "$tmp/posture.json"

# --- present: unchanged -----------------------------------------------------------------
printf '{"present_until": 9999999999}\n' > "$tmp/posture.json"
fixture
sa_pr $repo feat/x-5 merged
sa_thread t-5 idle 1 0 /wt/5 feat/x-5
check "present: a merge wakes at once, as before" "$repo#5 pr-merged" "$(event "$(W --timeout 5)")"

# --- away typed in work hours (held, not quiet): a run finished at its gate wakes at once ---
SA_NOW=$(date -d "2026-11-23 14:00" +%s)
jq -cn --argjson a "$(date -d "2026-11-23 13:50" +%s)" --argjson u "$(date -d "2026-11-23 17:00" +%s)" \
  '{away: {since: $a, until: $u}}' > "$tmp/posture.json"
fixture
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "Merge gate, ship 0.66.0. Unmet criteria: none."
check "away: a run finished at its gate wakes at once" "$repo#5 run-finished" "$(event "$(W --timeout 5)")"

finish
