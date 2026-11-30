#!/usr/bin/env bash
# super-agent's `scorecard review`, driven through its command line: a week of
# hand-built rows read against the targets (the day's row: super-agent-scorecard.test.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh

export HOME=$tmp/home CLAUDE_CONFIG_DIR='' T3CODE_THREAD_ID=''
sc=$s/scorecard.sh
card=$(dirname "$led")/scorecard.jsonl
bash "$s/ledger.sh" --ledger "$led" self th-own >/dev/null

# --- the weekly review over a full week ----------------------------------------
cat > "$tmp/targets.json" <<'JSON'
{"needs.alerted_twice": {"max": 0}, "timer.worst_minutes": {"max": 15}}
JSON
rowfor() { # <day> <alerted twice> <worst minutes> <watch blocks or "">
  jq -cn --arg d "$1" --argjson n "$2" --argjson m "$3" --arg b "${4:-}" \
    '{day: $d, messages: {count: 500}, needs: {alerted_twice: $n}, timer: {worst_minutes: $m},
      guards: (if $b == "" then null else {watch: {blocks: ($b | tonumber), passes: 0}} end)}'
}
week() { # the week of 9 to 15 Nov, with the given alerted-twice count on its Wednesday
  for d in 09 10 11 12 13 14 15; do rowfor "2026-11-$d" "$([ "$d" = 11 ] && echo "$1" || echo 0)" 10 "${2:-}"; done
}
V() { SA_NOW=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601') bash "$sc" review --ledger "$led" --targets "$tmp/targets.json" "$@"; }
week 0 > "$card"
out=$(V); rc=$?
check "a week where every target holds prints nothing, and the default week is the last full one" \
  '0 {"from":"2026-11-09","to":"2026-11-15"} 7 []' "$rc $(jq -c .week <<<"$out") $(jq .days <<<"$out") $(jq -c .needs <<<"$out")"
week 2 > "$card"
check "a number that missed its target is one row naming it (a number with no target raises none)" \
  '["Scorecard: needs.alerted_twice missed its target of 0 on 1 of 7 days (worst 2)."]' "$(V | jq -c .needs)"
jq -n '{"needs.alerted_twice": {max: 0, slice: 12}}' > "$tmp/pending.json"
week 0 | jq -c 'if .day == "2026-11-12" then .questions = {asked: 1, with_write: 1, turns: [{prompt_id: "p9", at: "2026-11-12T10:00:00Z", calls: [{tool: "Edit", call: "/a"}, {tool: "Edit", call: "/b"}]}]} else . end' > "$card"
check "the review lists each owner question turn that held a changing call" \
  '["Scorecard: the owner question at 2026-11-12T10:00:00Z (prompt p9) held a changing call: Edit; read the turn and take its sender from t3_thread_read."]' "$(V | jq -c .needs)"
week 2 > "$card"
check "a target still tagged with its slice raises no row" '[]' \
  "$(SA_NOW=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601') bash "$sc" review --ledger "$led" --targets "$tmp/pending.json" | jq -c .needs)"
{ for d in 19 20 21 22 23 24 25 26 27 28 29 30; do rowfor "2026-10-$d" 0 10 0; done
  for d in 01 02 03 04 05 06 07 08; do rowfor "2026-11-$d" 0 10 0; done; week 0 0; } > "$card"
check "a guard with zero blocks for four weeks is one row" \
  '["Scorecard: the watch guard blocked nothing for four weeks; delete it?"]' "$(V | jq -c .needs)"
{ for d in 20 21 22 23 24 25 26 27 28 29 30; do rowfor "2026-10-$d" 0 10 0; done
  for d in 01 02 03 04 05 06 07 08; do rowfor "2026-11-$d" 0 10 0; done; week 0 0; } > "$card"
check "a guard logged for less than four weeks raises none" '[]' "$(V | jq -c .needs)"
{ for d in 19 20 21 22 23 24 25 26 27 28 29 30; do rowfor "2026-10-$d" 0 10 0; done
  rowfor 2026-11-01 0 10 1; for d in 02 03 04 05 06 07 08; do rowfor "2026-11-$d" 0 10 0; done; week 0 0; } > "$card"
check "a guard that blocked once in the four weeks raises none" '[]' "$(V | jq -c .needs)"
{ rowfor 2026-09-01 0 10 0; week 0; } > "$card"
check "a guard logged before the four weeks but not in each of them raises none" '[]' "$(V | jq -c .needs)"
week 0 | grep -v 2026-11-15 > "$card"
check "a week missing a day's row is refused by name, exit 2" \
  '2 review failed: week 2026-11-09: no row for 2026-11-15; count it with row --day' \
  "$(out=$(V 2>/dev/null); echo "$? $(jq -r .error <<<"$out")")"
: > "$card"
check "a week with no row at all raises nothing" '0 []' "$(out=$(V); echo "$? $(jq -c .needs <<<"$out")")"
week 0 > "$card"; jq -n '{"needs.alerted_twice": 0}' > "$tmp/bad.json"
check "a target that is no {max} is refused, exit 2" 2 \
  "$(SA_NOW=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601') bash "$sc" review --ledger "$led" --targets "$tmp/bad.json" >/dev/null 2>&1; echo $?)"
for d in 02 03 04 05 06 07 08; do rowfor "2026-11-$d" 0 10; done > "$card"
check "--week reviews the week given" '{"from":"2026-11-02","to":"2026-11-08"} 7' \
  "$(V --week 2026-11-02 | jq -r '"\(.week | tojson) \(.days)"')"

# --- a window of work days: --from and --work-days, the work week from the fleet file -----------
printf '{"work_week": [0,1,2,3,4]}\n' > "$tmp/fleet.json"
W() { V --fleet "$tmp/fleet.json" "$@"; }
# Sunday 22 to Tuesday 24 Nov; the Saturday before missed its target, which a non-work day never raises
{ rowfor 2026-11-21 9 10; rowfor 2026-11-22 0 10; rowfor 2026-11-23 2 10; rowfor 2026-11-24 0 10; } > "$card"
out=$(W --from 2026-11-22 --work-days 3); rc=$?
check "three work days from a Sunday are read, and a target is judged over them alone" \
  '0 {"from":"2026-11-22","to":"2026-11-24"} 3 ["Scorecard: needs.alerted_twice missed its target of 0 on 1 of 3 days (worst 2)."]' \
  "$rc $(jq -c .week <<<"$out") $(jq .days <<<"$out") $(jq -c .needs <<<"$out")"
grep -v 2026-11-21 "$card" > "$tmp/c" && mv "$tmp/c" "$card"
check "a window starting on a non-work day with no row starts at the next work day" '0 {"from":"2026-11-22","to":"2026-11-24"} 3' \
  "$(out=$(W --from 2026-11-21 --work-days 3); echo "$? $(jq -c .week <<<"$out") $(jq .days <<<"$out")")"
grep -v 2026-11-23 "$card" > "$tmp/c" && mv "$tmp/c" "$card"
check "a work day in the window with no row is refused by name, exit 2" \
  '2 review failed: work days from 2026-11-21: no row for 2026-11-23; count it with row --day' \
  "$(out=$(W --from 2026-11-21 --work-days 3 2>/dev/null); echo "$? $(jq -r .error <<<"$out")")"
{ rowfor 2026-11-23 0 10; rowfor 2026-11-24 0 10; rowfor 2026-11-25 0 10; } > "$card"
check "with no work_week in the fleet file the work week is Monday to Friday" '{"from":"2026-11-23","to":"2026-11-25"}' \
  "$(printf '{}\n' > "$tmp/fleet0.json"; V --fleet "$tmp/fleet0.json" --from 2026-11-21 --work-days 3 | jq -c .week)"
usage_line=$(bash "$sc" --help | sed -n 1p)
for args in "--week 2026-11-23 --from 2026-11-23 --work-days 3" "--from 2026-11-23" "--work-days 3" "--from 2026-11-23 --work-days 0"; do
  # shellcheck disable=SC2086  # each case is a flag list
  check "review $args is a usage error, exit 2" "2 $usage_line" "$(out=$(W $args 2>/dev/null); echo "$? $(jq -r .error <<<"$out")")"
done
printf '{"work_week": [7]}\n' > "$tmp/fleet7.json"
check "a work_week the fleet validation refuses is a usage error, exit 2" 2 \
  "$(V --fleet "$tmp/fleet7.json" --from 2026-11-23 --work-days 3 >/dev/null 2>&1; echo $?)"

# the review sums a week's refusals and raises no row for them
week 0 | jq -c 'if .day == "2026-11-10" then .call_guard = {refused: 2, told: 0} elif .day == "2026-11-13" then .call_guard = {refused: 3, told: 1} else .call_guard = {refused: 0, told: 0} end' > "$card"
check "the review counts the week's call guard refusals" '{"refused":5,"merge_refused":0}' "$(V | jq -c .call_guard)"
check "and raises no row for them" '[]' "$(V | jq -c .needs)"
week 0 | jq -c 'del(.call_guard)' > "$card"
check "a week of rows with no call_guard counts 0" '{"refused":0,"merge_refused":0}' "$(V | jq -c .call_guard)"

# merges refused and untold ask-first calls: summed, and each untold call read at the review
week 0 | jq -c 'if .day == "2026-11-11" then .call_guard = {refused: 2, told: 0, merge_refused: 2}
  | .ask_first = {calls: 2, untold: 1, untold_calls: [{at: "2026-11-11T10:00:00Z", class: "issue", call: "gh issue close 9"}]} else . end' > "$card"
check "the review sums merges refused and untold ask-first calls" '{"merge_refused":2,"untold":1}' "$(V | jq -c '{merge_refused: .call_guard.merge_refused, untold: .ask_first.untold}')"
check "and lists the untold call for the owner to read" 1 "$(V | jq '[.needs[] | select(startswith("Scorecard: an ask-first issue call at 2026-11-11T10:00:00Z"))] | length')"

# --- the week's quota balance, from quota.jsonl beside the ledger -------------------------------------
# One instance at its floor while another ended a weekly window with over 30% left is imbalanced (1).
dir=$(dirname "$led")
rm -f "$dir/quota.jsonl"
jq -n '{"quota.imbalanced": {max: 0}}' > "$tmp/qt.json"
QV() { SA_NOW=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601') bash "$sc" review --ledger "$led" --targets "$tmp/qt.json"; }
ep() { date -u -d "$1" +%s; }
rin=$(ep 2026-11-12T12:00:00Z) rout=$(ep 2026-11-19T12:00:00Z)
inst() { # <driver> <weekly remaining> <5h remaining> <weekly resets_at> [status]
  jq -cn --arg d "$1" --argjson w "$2" --argjson h "$3" --argjson r "$4" --arg st "${5:-available}" \
    '{driver: $d, status: $st, reason: null, auth: "ok", auth_reason: null,
      buckets: [{id: "session", window: "5h", remaining: $h, resets_at: null}, {id: "week", window: "weekly", remaining: $w, resets_at: $r}]}'
}
rd() { # <read_at> <floors json> <name=instance json>...
  local at=$1 f=$2; shift 2
  printf '%s\n' "$@" | jq -Rn --arg at "$at" --argjson f "$f" '{read_at: $at, wake: null, floors: $f, providers: ([inputs | capture("^(?<k>[^=]+)=(?<v>.*)$") | {key: .k, value: (.v | fromjson)}] | from_entries)}'
}
imb() { QV | jq -c '.quota.imbalanced'; }
week 0 > "$card"
check "with no quota.jsonl the week's quota number is null, never an error, and raises no row" 'null []' "$(out=$(QV); echo "$(jq -c .quota.imbalanced <<<"$out") $(jq -c .needs <<<"$out")")"
# a is a Claude account that hit the weekly floor on the 10th; b a Codex account whose window reset on the 12th with half left
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.5 1 "$rin")"
  rd 2026-11-12T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.5 1 "$rin")"
  rd 2026-11-12T18:00:00Z '{}' "a=$(inst claude 0.4 0.9 "$rout")" "b=$(inst codex 0.9 1 "$rout")"; } > "$dir/quota.jsonl"
check "one instance at its floor while another's window ended with 50% left: imbalanced" 1 "$(imb)"
check "and the review names both in one row" '["Scorecard: quota.imbalanced missed its target of 0: a hit its quota floor while b ended a weekly window with 50% left; read whether routing should have spent b first."]' "$(QV | jq -c .needs)"
jq -n '{"quota.imbalanced": {max: 0, slice: 7}}' > "$tmp/qt2.json"
check "a target still tagged with its slice raises no row, the number still counted" '1 []' \
  "$(out=$(SA_NOW=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601') bash "$sc" review --ledger "$led" --targets "$tmp/qt2.json"); echo "$(jq -c .quota.imbalanced <<<"$out") $(jq -c .needs <<<"$out")")"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.5 1 "$rin")"
  rd 2026-11-12T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.3 1 "$rin")"
  rd 2026-11-12T18:00:00Z '{}' "a=$(inst claude 0.4 0.9 "$rout")" "b=$(inst codex 0.9 1 "$rout")"; } > "$dir/quota.jsonl"
check "a window that ended with 30% left or less is no spare" 0 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.5 0.9 "$rout")" "b=$(inst codex 0.5 1 "$rin")"
  rd 2026-11-12T18:00:00Z '{}' "a=$(inst claude 0.4 0.9 "$rout")" "b=$(inst codex 0.9 1 "$rout")"; } > "$dir/quota.jsonl"
check "no instance at its floor: balanced" 0 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.5 0.9 "$rin")"
  rd 2026-11-12T18:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")"; } > "$dir/quota.jsonl"
check "one instance that both left a window unspent and hit the floor is no imbalance between two" 0 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "a window ends at its instance's last read when its reset falls inside the week" 1 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.6 1 "$rout")"; } > "$dir/quota.jsonl"
check "a reset after the week ends no window in it" 0 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.08 0.9 "$rout")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "the default weekly reserve is 5%: 8% left is no floor" 0 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{"weekly_reserve":0.1}' "a=$(inst claude 0.08 0.9 "$rout")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "that read's own weekly_reserve is the floor" 1 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.08 0.9 "$rout" | jq -c '. + {floors: {weekly_reserve: 0.1}}')" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "an instance's own floors beat the read's and the default (#1392)" 1 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$(ep 2026-11-10T10:30:00Z)")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "a weekly bucket under the reserve in the hour before its reset is no floor hit, as route and review-check read it (#1392)" 0 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.5 0.05 "$rout")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "a Claude instance under the default 10% five-hour floor hit its floor" 1 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{"five_hour":0.02}' "a=$(inst claude 0.5 0.05 "$rout")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "that read's own five_hour floor decides it" 0 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst codex 0.5 0.05 "$rout")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "a codex instance's five-hour bucket under the default floor is a floor too (the 5 hour floor is every driver's)" 1 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.6 1 "$rin" unknown)"; } > "$dir/quota.jsonl"
check "an instance that was not readable counts for neither side" 0 "$(imb)"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst grok 0.02 0.9 "$rout")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "a driver with no quota read counts for neither side" 0 "$(imb)"
{ rd 2026-11-08T23:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.6 1 "$rin")"
  rd 2026-11-16T00:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")" "b=$(inst codex 0.6 1 "$rin")"; } > "$dir/quota.jsonl"
check "reads outside the week are not read" 0 "$(imb)"
printf '%s\n' "$(rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.02 0.9 "$rout")")" '{"read_at":' > "$dir/quota.jsonl"
check "a quota.jsonl with a malformed line is refused by name, exit 2" "2 $dir/quota.jsonl: not JSON lines" \
  "$(out=$(QV 2>/dev/null); echo "$? $(jq -r .error <<<"$out")")"
rm -f "$dir/quota.jsonl"

# --- Codex reviews (#1392): the read share by size, the weekly quota left unused, refusals after a pass ---
# a codex instance whose weekly window ended in the week with 50% left, the check's log of the week's decisions,
# and the ledger's open usage-limit rows
jq -n '{"codex_reviews.weekly_unused": {max: 30}, "codex_reviews.refused_after_pass": {max: 0}}' > "$tmp/cx.json"
CV() { SA_NOW=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601') bash "$sc" review --ledger "$led" --targets "$tmp/cx.json"; }
ck() { # <at> <repo> <pr> <size> <verdict>: one line of review-checks.jsonl
  jq -cn --arg at "$1" --arg r "$2" --argjson pr "$3" --arg sz "$4" --arg v "$5" \
    '{at: $at, repo: $r, pr: $pr, lines: (if $sz == "large" then 300 else 100 end), size: $sz, instance: "cx", verdict: $v, step: "x", reason: "x"}'
}
rm -f "$dir/quota.jsonl" "$dir/review-checks.jsonl"
check "with no logs the codex numbers are null, never an error, and raise no row" 'null null null []' \
  "$(out=$(CV); echo "$(jq -c .codex_reviews.read_share <<<"$out") $(jq -c .codex_reviews.weekly_unused <<<"$out") $(jq -c .codex_reviews.refused_after_pass <<<"$out") $(jq -c .needs <<<"$out")")"
{ ck 2026-11-10T10:00:00Z o/r 1 large request; ck 2026-11-10T11:00:00Z o/r 2 large skip; ck 2026-11-10T11:00:00Z o/r 6 large skip
  ck 2026-11-10T11:00:00Z o/r 7 large skip
  ck 2026-11-10T12:00:00Z o/r 3 small request; ck 2026-11-10T12:00:00Z o/r 4 small skip; ck 2026-11-10T13:00:00Z o/r 4 small request
  ck 2026-11-10T12:00:00Z o/r 5 small request; ck 2026-11-10T12:00:00Z o/r 8 small skip
  ck 2026-11-10T12:00:00Z o/r 9 small request | jq -c '.verdict = "unchecked" | .size = null | .step = null'
  ck 2026-11-02T12:00:00Z o/r 10 large skip; } > "$dir/review-checks.jsonl"
check "the read share is the share of the week's distinct PRs requested, by size, the last decision on a PR counting" '{"large":0.25,"small":0.75}' \
  "$(CV | jq -c .codex_reviews.read_share)"
{ rd 2026-11-10T10:00:00Z '{}' "b=$(inst codex 0.5 1 "$rin")"
  rd 2026-11-12T18:00:00Z '{}' "b=$(inst codex 0.9 1 "$rout")"; } > "$dir/quota.jsonl"
check "a weekly window of a codex instance that ended in the week is reported as the points left" '[{"instance":"b","unused":50}]' \
  "$(CV | jq -c .codex_reviews.weekly_unused)"
check "above 30 raises one row naming the instance and the figure" '["Scorecard: codex_reviews.weekly_unused missed its target of 30: b ended a weekly window with 50% unused; read whether the quota check skipped reviews it should have requested."]' \
  "$(CV | jq -c .needs)"
{ rd 2026-11-10T10:00:00Z '{}' "b=$(inst codex 0.2 1 "$rin")"; } > "$dir/quota.jsonl"
check "a window that ended at or under 30 raises no row" '[{"instance":"b","unused":20}] []' "$(out=$(CV); echo "$(jq -c .codex_reviews.weekly_unused <<<"$out") $(jq -c .needs <<<"$out")")"
{ rd 2026-11-10T10:00:00Z '{}' "a=$(inst claude 0.5 1 "$rin")"; } > "$dir/quota.jsonl"
check "a window of another driver is not a codex number" '[]' "$(CV | jq -c .codex_reviews.weekly_unused)"
rm -f "$dir/quota.jsonl"
check "no refused notice, no refusal after a pass" 0 "$(CV | jq -c .codex_reviews.refused_after_pass)"
SA_NOW=$(date -u -d 2026-11-10T14:00:00Z +%s) bash "$s/ledger.sh" --ledger "$led" limit o/r --reviewer codex >/dev/null
SA_NOW=$(date -u -d 2026-11-10T14:00:00Z +%s) bash "$s/ledger.sh" --ledger "$led" limit o/q --reviewer codex >/dev/null
SA_NOW=$(date -u -d 2026-11-10T14:00:00Z +%s) bash "$s/ledger.sh" --ledger "$led" limit o/s --reviewer claude >/dev/null
check "a codex usage-limit notice in a repo with an earlier request is a refusal after a pass; one with none, or a claude one, is not" 1 "$(CV | jq -c .codex_reviews.refused_after_pass)"
check "and raises one row naming the repo" '["Scorecard: codex_reviews.refused_after_pass missed its target of 0: 1 Codex usage-limit notice followed a request the check passed (o/r); read whether the check'"'"'s floors or its reading are wrong."]' \
  "$(CV | jq -c .needs)"
{ ck 2026-11-10T10:00:00Z O/R 1 large request; } > "$dir/review-checks.jsonl"
check "a repo in another case is the same repo" 1 "$(CV | jq -c .codex_reviews.refused_after_pass)"
{ ck 2026-11-02T10:00:00Z o/r 1 large request; } > "$dir/review-checks.jsonl"
check "a request from an earlier week is no pass for this week's notice" 0 "$(CV | jq -c .codex_reviews.refused_after_pass)"
{ ck 2026-11-11T10:00:00Z o/r 1 large request; } > "$dir/review-checks.jsonl"
check "nor is one that came after the notice" 0 "$(CV | jq -c .codex_reviews.refused_after_pass)"
printf '%s\n' '{"at":' > "$dir/review-checks.jsonl"
check "a review-checks.jsonl with a malformed line is refused by name, exit 2" "2 $dir/review-checks.jsonl: not JSON lines" \
  "$(out=$(CV 2>/dev/null); echo "$? $(jq -r .error <<<"$out")")"
rm -f "$dir/review-checks.jsonl"

finish
