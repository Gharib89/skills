#!/usr/bin/env bash
# super-agent's `scorecard review --once`, the morning report's weekly review step:
# it runs on its own cadence, whether or not a handover is due, records a ledger
# need per line of its `needs`, and the `scorecard-reviewed` mark beside the
# ledger keeps it to once a week.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh

source tests/super-agent-scorecard-review-lib.sh
mark=$(dirname "$led")/scorecard-reviewed
now=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601')
O() { SA_NOW=${at:-$now} bash "$sc" review --once --ledger "$led" --targets "$tmp/targets.json" "$@"; }
needs() { jq -c '[(.needs // [])[] | select(.reason == "scorecard") | .key]' "$led"; }

# A skill copy that is current, so `handover.sh --due` answers false and no handover runs.
loaded=$(sed -n 's/^  version: //p' "$s/../SKILL.md")
sa_skill_file Gharib89/skills skills/super-agent/SKILL.md "$loaded"
check "the day's handover is not due" false "$(bash "$s/handover.sh" --due | jq -r .due)"

week 2 > "$card"
out=$(O); rc=$?
check "the review step runs on a day no handover is due, and its needs lines are ledger needs" \
  '0 ["task:review-2026-11-09-1"] 2026-11-09' "$rc $(needs) $(cat "$mark")"
check "the need says the line, an offer the owner can look into or dismiss" \
  '{"reason":"scorecard","class":"offer","why":"Scorecard: needs.alerted_twice missed its target of 0 on 1 of 7 days (worst 2).","options":["Look into it","Dismiss it"]}' \
  "$(jq -c '.needs[] | select(.key == "task:review-2026-11-09-1") | {reason, class, why, options: [.options[].label]}' "$led")"
check "the answer is the review's" '["Scorecard: needs.alerted_twice missed its target of 0 on 1 of 7 days (worst 2)."]' "$(jq -c .needs <<<"$out")"

bash "$s/ledger.sh" --ledger "$led" unneed task:review-2026-11-09-1 >/dev/null
out=$(at=$((now + 86400)) O); rc=$?
check "a second run in the same week answers null and adds no need: the mark holds" '0 null []' "$rc $out $(needs)"

week 0 > "$card"; for d in 16 17 18 19 20 21 22; do rowfor "2026-11-$d" "$([ "$d" = 18 ] && echo 3 || echo 0)" 10; done >> "$card"
out=$(at=$((now + 7 * 86400)) O); rc=$?
check "the first run in a new week reviews the previous full week" \
  '0 2026-11-16 ["task:review-2026-11-16-1"] 2026-11-16' "$rc $(jq -r .week.from <<<"$out") $(needs) $(cat "$mark")"

rm -f "$mark"; week 0 | grep -v 2026-11-15 > "$card"
out=$(O 2>/dev/null); rc=$?
check "a review that fails exits 2 naming why, and marks no week" "2 true absent" \
  "$rc $(jq -r '.error | contains("no row for 2026-11-15")' <<<"$out") $([ -f "$mark" ] && echo present || echo absent)"

cp -r "$s/.." "$tmp/sa" && mv "$tmp/sa/scripts/scorecard.sh" "$tmp/sa/scripts/scorecard-real.sh"
printf '#!/usr/bin/env bash\n[ "$2" = --once ] && exec bash %q "$@"\nexit 1\n' "$tmp/sa/scripts/scorecard-real.sh" > "$tmp/sa/scripts/scorecard.sh"
out=$(SA_NOW=$now bash "$tmp/sa/scripts/scorecard.sh" review --once --ledger "$led" --targets "$tmp/targets.json" 2>/dev/null); rc=$?
check "a review that dies with no output still answers JSON naming it, and marks no week" '2 {"error":"the review failed"} absent' \
  "$rc $out $([ -f "$mark" ] && echo present || echo absent)"

printf '#!/usr/bin/env bash\n[ "$2" = --once ] && exec bash %q "$@"\necho {}\n' "$tmp/sa/scripts/scorecard-real.sh" > "$tmp/sa/scripts/scorecard.sh"
out=$(SA_NOW=$now bash "$tmp/sa/scripts/scorecard.sh" review --once --ledger "$led" --targets "$tmp/targets.json" 2>/dev/null); rc=$?
check "a review answer with no needs list is refused, and marks no week" '2 {"error":"the review answer holds no needs list"} absent' \
  "$rc $out $([ -f "$mark" ] && echo present || echo absent)"

printf '{"needs":["Scorecard: an ask-first issue call had no ruling: gh issue close 9\\n  --comment done; read it."]}\n' > "$tmp/multi.json"
printf '#!/usr/bin/env bash\n[ "$2" = --once ] && exec bash %q "$@"\ncat %q\n' "$tmp/sa/scripts/scorecard-real.sh" "$tmp/multi.json" > "$tmp/sa/scripts/scorecard.sh"
SA_NOW=$now bash "$tmp/sa/scripts/scorecard.sh" review --once --ledger "$led" --targets "$tmp/targets.json" >/dev/null 2>&1
check "a row that holds a newline is one need, its why on one line" \
  '["Scorecard: an ask-first issue call had no ruling: gh issue close 9 --comment done; read it."]' \
  "$(jq -c '[.needs[] | select(.key | startswith("task:review-2026-11-09")) | .why]' "$led")"
rm -f "$mark"

check "--once reviews only the last full week: --week is refused" 2 "$(O --week 2026-11-02 >/dev/null 2>&1; echo $?)"
check "--once is review's alone" 2 "$(bash "$sc" row --once --ledger "$led" >/dev/null 2>&1; echo $?)"
finish
