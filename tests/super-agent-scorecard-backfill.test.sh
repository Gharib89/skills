#!/usr/bin/env bash
# super-agent's `scorecard row` with no --day: every day after the latest row
# through yesterday is counted, a day with no transcript skipped (a day's own row:
# super-agent-scorecard.test.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
source tests/super-agent-scorecard-lib.sh

# --- no --day: every day after the latest row through yesterday ------------------
on() { # <day> <id>: a wake with one message on that day
  u "${1}T10:00:00Z" "why is #7 still open?"; a "${1}T10:00:05Z" "$2" "$(use 1 0 1)" "[$(txt "On $1.")]"; }
{ on 2026-11-20 b1; on 2026-11-22 b2; } > "$tmp/t5.jsonl"
printf '{"day":"2026-11-19","kept":true}\n' > "$card"
B() { SA_NOW=$(jq -n "\"$1T08:00:00Z\" | fromdateiso8601") R --transcript "$tmp/t5.jsonl" --version 9.9.9; }
out=$(B 2026-11-23); rc=$?
check "the days after the latest row are counted, a day with no transcript skipped, exit 0" \
  '0 ["2026-11-20","2026-11-22"] [{"day":"2026-11-21","why":"no transcript"}]' \
  "$rc $(jq -c .counted <<<"$out") $(jq -c .skipped <<<"$out")"
check "the card holds the old row and one row per counted day, each with its own messages" \
  '[["2026-11-19",true],["2026-11-20",1],["2026-11-22",1]]' "$(jq -sc 'map([.day, (.kept // .messages.count)])' "$card")"
check "a second run the same day counts nothing and leaves the card" '[] [] 3' \
  "$(out=$(B 2026-11-23); echo "$(jq -c .counted <<<"$out") $(jq -c .skipped <<<"$out") $(wc -l < "$card" | tr -d ' ')")"
rm -f "$card"
check "with no scorecard.jsonl yet only yesterday is counted, never history" '["2026-11-22"] []' \
  "$(out=$(B 2026-11-23); echo "$(jq -c .counted <<<"$out") $(jq -c .skipped <<<"$out")")"

printf '{"day":"2025-10-01","kept":true}\n' > "$card"
check "a latest row over 400 days back is caught up in one run, every day through yesterday" '2025-10-02 2026-11-22 417' \
  "$(out=$(B 2026-11-23); jq -r '[.counted[], .skipped[].day] | sort | "\(first) \(last) \(length)"' <<<"$out")"

finish
