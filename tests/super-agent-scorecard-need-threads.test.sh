#!/usr/bin/env bash
# super-agent's `scorecard row` on need threads (#1398): `needs.away` counts the blocking needs
# raised while away (the alert and reminder lines `status` marks `away`), those that reached
# the phone as a need thread that asked the owner (`asked` in `need-threads.jsonl`), those whose
# thread the T3 service log shows waiting for input, and the median minutes from the alert to
# the answer; the review judges `unreached` against the shipped target of 0.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
source tests/super-agent-scorecard-lib.sh
export TZ=UTC

bash "$s/ledger.sh" --ledger "$led" add --repo acme/widgets --number 7 --thread th-7 --worktree /wt/7 --branch b-7 >/dev/null
{ u "${day}T06:00:00Z" "good morning"; a "${day}T06:20:00Z" m1 "$(use 1 0 1)" "[$(txt "one")]"; } > "$tmp/t.jsonl"
A() { jq -cn --arg at "${day}T$1" --arg e "$2" --arg k "acme/widgets#$3" --arg c "$4" --argjson away "$5" \
  '{at: $at, event: $e, key: $k, action: "Merge widgets#\($k | sub("^.*#"; "")) now", class: $c} + (if $away then {away: true} else {} end)'; }
N() { jq -cn --arg at "${day}T$1" --arg e "$2" --arg k "acme/widgets#$3" --arg t "$4" \
  '{at: $at, event: $e, key: $k, action: "Merge widgets#\($k | sub("^.*#"; "")) now", thread: $t, via: "ask"}'; }
{ A 10:00:00Z alert 7 blocking true      # reached, answered 20 minutes later
  A 11:00:00Z alert 8 blocking true      # no thread ever asked the owner
  A 11:30:00Z alert 9 blocking true      # reached, never answered
  A 12:00:00Z alert 10 blocking false    # raised at the desk
  A 12:00:00Z alert 11 offer true; } > "$dir/needs-alerts.jsonl"   # an offer
{ N 10:01:00Z started 7 th-a; N 10:02:00Z asked 7 th-a; N 10:20:00Z answered 7 th-a
  N 11:31:00Z started 9 th-c; N 11:33:00Z asked 9 th-c; } > "$dir/need-threads.jsonl"
slog=$tmp/boot-service.log
# one `publishing agent activity` entry per phase change, the time with no date (scorecard/README.md)
wi() { printf '[%s.100] INFO (#1): agent activity publish completed\n  {\n    environmentId: '"'"'env-x'"'"',\n    threadId: '"'"'%s'"'"',\n    projectId: null,\n    statePhase: '"'"'%s'"'"',\n    hasState: true,\n    reason: '"'"'snapshot'"'"'\n  }\n' "$1" "$2" "$3"; }
{ wi 10:02:05 th-a waiting_for_input; wi 10:25:00 th-a completed; wi 11:34:00 th-other waiting_for_input; } > "$slog"
/usr/bin/touch -d "${day} 20:00:00" "$slog"
NA() { SA_T3_SERVICE_LOG=${2:-$slog} R --day "$day" --transcript "$tmp/t.jsonl" --version 9.9.9 --thread pinned-1 | jq -c ".row.needs.away${1:-}"; }
check "needs.away: the blocking alerts raised while away, those that reached the phone, the service log's own count, the median minutes to an answer" \
  '{"raised":3,"reached":2,"service_log":1,"unreached":1,"answer_median_minutes":20}' "$(NA)"
check "with no readable service log the cross-check is null, never 0" 'null' "$(NA .service_log "$tmp/none.log")"
check "a day with none raised while away has nothing unreached" '{"raised":0,"reached":0,"service_log":0,"unreached":0,"answer_median_minutes":null}' \
  "$(rm -f "$dir/needs-alerts.jsonl" "$dir/need-threads.jsonl"; NA)"

# the review judges unreached against its shipped target of 0, and a null is no miss
printf '{"day":"%s","needs":{"away":{"raised":3,"reached":2,"unreached":1}}}\n' "$day" > "$card"
printf '{"work_week": [4]}\n' > "$tmp/fleet.json"
check "the review raises a row for a day with a need that never reached the phone" '["Scorecard: needs.away.unreached missed its target of 0 on 1 of 1 days (worst 1)."]' \
  "$(bash "$sc" review --ledger "$led" --fleet "$tmp/fleet.json" --from "$day" --work-days 1 | jq -c '.needs | map(select(startswith("Scorecard: needs.away")))')"
printf '{"day":"%s","needs":{"away":{"raised":0,"reached":0,"unreached":0}}}\n' "$day" > "$card"
check "none unreached raises nothing" '[]' \
  "$(bash "$sc" review --ledger "$led" --fleet "$tmp/fleet.json" --from "$day" --work-days 1 | jq -c '.needs | map(select(startswith("Scorecard: needs.away")))')"

finish
