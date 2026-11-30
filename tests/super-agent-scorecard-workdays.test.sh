#!/usr/bin/env bash
# super-agent's `scorecard review --from <day> --work-days <n>`: a window of
# work days from the fleet file's work week (the weekly review:
# super-agent-scorecard-review.test.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
source tests/super-agent-scorecard-review-lib.sh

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

dir=$(dirname "$led")
# a work-day window over a weekend reads no log line from the weekend between its work days
{ rowfor 2026-11-20 0 10; rowfor 2026-11-23 0 10; rowfor 2026-11-24 0 10; } > "$card"
{ ck 2026-11-20T10:00:00Z o/r 1 large request; ck 2026-11-21T10:00:00Z o/r 2 large skip
  ck 2026-11-22T10:00:00Z o/r 3 large skip; ck 2026-11-24T10:00:00Z o/r 4 large request; } > "$dir/review-checks.jsonl"
check "a work-day window skips the weekend's review decisions" '{"from":"2026-11-20","to":"2026-11-24"} {"large":1,"small":null}' \
  "$(out=$(V --fleet "$tmp/fleet0.json" --from 2026-11-20 --work-days 3); echo "$(jq -c .week <<<"$out") $(jq -c .codex_reviews.read_share <<<"$out")")"
rm -f "$dir/review-checks.jsonl"

finish
