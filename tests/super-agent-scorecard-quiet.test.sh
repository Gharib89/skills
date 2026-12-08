#!/usr/bin/env bash
# super-agent's `scorecard row` on the owner's absence (#1397): `messages.per_hour_not_typing`,
# the pinned thread's messages per hour inside gaps of an hour or more between the owner's own
# typed messages, over all such gaps and over the part of them in off hours or away; and
# `pushes`, the turn-end pushes of the pinned thread read from the T3 service log, and of those the
# ones in off hours and the ones inside the away window (#1398).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
source tests/super-agent-scorecard-lib.sh
export TZ=UTC

bash "$s/ledger.sh" --ledger "$led" add --repo acme/widgets --number 7 --thread th-7 --worktree /wt/7 --branch b-7 >/dev/null

# 2026-11-19 is a Thursday: work hours 09:00-18:00 by default. The owner types at 06:00 and 12:00
# (a 6 hour gap, 3 of them before work) and at 12:30 (a gap under an hour); a timer wake at 10:30
# is no owner message and breaks no gap.
{ u "${day}T06:00:00Z" "good morning"
  a "${day}T06:20:00Z" m1 "$(use 1 0 1)" "[$(txt "one")]"
  a "${day}T06:40:00Z" m2 "$(use 1 0 1)" "[$(txt "two")]"
  a "${day}T07:00:00Z" m3 "$(use 1 0 1)" "[$(txt "three")]"
  a "${day}T07:30:00Z" m4 "$(use 1 0 1)" "[$(txt "four")]"
  a "${day}T10:00:00Z" m5 "$(use 1 0 1)" "[$(txt "five")]"
  u "${day}T10:30:00Z" "Wake timer: no watcher is running. Run the wake command."
  u "${day}T12:00:00Z" "back"
  a "${day}T12:15:00Z" m6 "$(use 1 0 1)" "[$(txt "six")]"
  u "${day}T12:30:00Z" "and another thing"
  a "${day}T13:00:00Z" m7 "$(use 1 0 1)" "[$(txt "seven")]"; } > "$tmp/t.jsonl"

pq() { R --day "$day" --transcript "$tmp/t.jsonl" --version 9.9.9 --thread pinned-1 | jq -c .row.messages.per_hour_not_typing; }
check "messages in gaps of an hour or more between owner messages, over all of them and the part in off hours" \
  '{"threshold_minutes":60,"all":{"hours":6,"messages":5,"per_hour":0.83},"quiet":{"hours":3,"messages":4,"per_hour":1.33},"quiet_share":0.8}' \
  "$(pq)"

# an away typed for 10:00 to 11:00 adds that hour, and its first message, to the quiet part
from=$(date -u -d "${day}T10:00:00Z" +%s)
printf '{"away": {"since": %s, "until": %s}}\n' "$from" "$((from + 3600))" > "$dir/posture.json"
check "an away window from posture.json counts as quiet too" '{"hours":4,"messages":5,"per_hour":1.25}' \
  "$(pq | jq -c .quiet)"
printf '{"away": {"since": %s, "until": %s}, "back": {"at": %s, "since": %s}}\n' "$from" "$((from + 3600))" "$((from + 1800))" "$from" > "$dir/posture.json"
check "a back typed ends the away where it was typed" '{"hours":3.5,"messages":5,"per_hour":1.43}' \
  "$(pq | jq -c .quiet)"
# the shape `posture.sh back` writes: the away removed, the stretch it ended in `back`
printf '{"back": {"at": %s, "since": %s}}\n' "$((from + 1800))" "$from" > "$dir/posture.json"
check "after a real back, the window comes from back" '{"hours":3.5,"messages":5,"per_hour":1.43}' \
  "$(pq | jq -c .quiet)"
printf '{"back": {"at": %s, "since": null}}\n' "$((from + 1800))" > "$dir/posture.json"
check "a back typed while present adds no window" '{"hours":3,"messages":4,"per_hour":1.33}' \
  "$(pq | jq -c .quiet)"
printf '{"away": "x"}\n' > "$dir/posture.json"
check_rc "a posture file of the wrong shape exits 2" 2 "$(R --day "$day" --transcript "$tmp/t.jsonl" --version 9.9.9 >/dev/null 2>&1; echo $?)"
rm -f "$dir/posture.json"

check "a day the owner typed every half hour has no gap to rate: null, never 0" '{"all":{"hours":0,"messages":0,"per_hour":null},"quiet":{"hours":0,"messages":0,"per_hour":null}}' \
  "$({ u "${day}T06:00:00Z" a; a "${day}T06:10:00Z" n1 "$(use 1 0 1)" "[$(txt x)]"; u "${day}T06:30:00Z" b; } > "$tmp/t2.jsonl"
     R --day "$day" --transcript "$tmp/t2.jsonl" --version 9.9.9 | jq -c '.row.messages.per_hour_not_typing | {all, quiet}')"

# --- pushes: the T3 service log, one `publishing agent activity` entry per push, the time with no date ---
# pe <time> <thread> <phase>: one push entry; other lines carry a statePhase too and must not count.
pe() { printf '[%s.100] INFO (#1): publishing agent activity for thread\n  {\n    environmentId: '"'"'env-x'"'"',\n    threadId: '"'"'%s'"'"',\n    projectId: null,\n    statePhase: '"'"'%s'"'"',\n    hasState: true,\n    reason: '"'"'snapshot'"'"'\n  }\n' "$1" "$2" "$3"; }
other() { printf '[%s.200] INFO (#1): some other entry\n  {\n    threadId: '"'"'pinned-1'"'"',\n    statePhase: '"'"'completed'"'"',\n    shell: { found: true }\n  }\n' "$1"; }
slog=$tmp/boot-service.log
{ pe 23:30:00 pinned-1 completed
  pe 07:00:00 pinned-1 starting; pe 07:00:05 pinned-1 running; pe 07:00:20 pinned-1 completed
  pe 07:05:00 other-1 completed; other 08:00:00; pe 08:55:00 pinned-1 failed
  pe 10:00:00 pinned-1 completed; pe 19:00:00 pinned-1 completed; } > "$slog"
/usr/bin/touch -d "${day} 20:00:00" "$slog"
P() { SA_T3_SERVICE_LOG=$slog R --transcript "$tmp/t.jsonl" --version 9.9.9 --thread pinned-1 "$@" | jq -c .row.pushes; }
check "the pinned thread's completed and failed pushes, and those in off hours; the date counted back from the log's last write" \
  '{"turn_end":4,"off_hours":3,"away":0}' "$(P --day "$day")"
check "the day before holds the 23:30 push, in off hours" '{"turn_end":1,"off_hours":1,"away":0}' "$(P --day 2026-11-18)"
# an away typed from 09:30 to 10:30 holds the 10:00 push, which is in work hours
from=$(date -u -d "${day}T09:30:00Z" +%s)
printf '{"away": {"since": %s, "until": %s}}\n' "$from" "$((from + 3600))" > "$dir/posture.json"
check "the pushes inside the away window are counted as away" '{"turn_end":4,"off_hours":3,"away":1}' "$(P --day "$day")"
rm -f "$dir/posture.json"
printf '{"work_week": [4], "work_hours": "07:00-11:00"}\n' > "$tmp/fleet.json"
check "off hours follow the fleet file's work_week and work_hours" '{"turn_end":4,"off_hours":1,"away":0}' "$(P --day "$day" --fleet "$tmp/fleet.json")"
check "a missing service log is null, never 0" null "$(SA_T3_SERVICE_LOG=$tmp/none.log R --day "$day" --transcript "$tmp/t.jsonl" --version 9.9.9 --thread pinned-1 | jq -c .row.pushes)"
check "a row with no thread id to match reads null too" null "$(SA_T3_SERVICE_LOG=$slog R --day "$day" --transcript "$tmp/t.jsonl" --version 9.9.9 | jq -c .row.pushes)"

# the review judges both against the shipped targets, and a null is no miss
printf '{"day":"%s","messages":{"per_hour_not_typing":{"quiet":{"per_hour":2}}},"pushes":{"off_hours":3}}\n' "$day" > "$card"
check "the review raises a row for each number over its target" \
  '["Scorecard: messages.per_hour_not_typing.quiet.per_hour missed its target of 1 on 1 of 1 days (worst 2).","Scorecard: pushes.off_hours missed its target of 0 on 1 of 1 days (worst 3)."]' \
  "$(bash "$sc" review --ledger "$led" --fleet "$tmp/fleet.json" --from "$day" --work-days 1 | jq -c '.needs | map(select(startswith("Scorecard: messages.per") or startswith("Scorecard: pushes")))')"
printf '{"day":"%s","messages":{"per_hour_not_typing":{"quiet":{"per_hour":null}}},"pushes":null}\n' "$day" > "$card"
check "a null number raises nothing" '[]' \
  "$(bash "$sc" review --ledger "$led" --fleet "$tmp/fleet.json" --from "$day" --work-days 1 | jq -c .needs)"

# --- pushes_linked: every linked machine's own service log, read over its fleet-file ssh string (#1400) ---
# alpha and beta are linked, gamma is check-only (never read); each answers with the log's mtime, then the log.
jq -n '{machines: {alpha: {environment_id: "env-a", ssh: "alpha"}, beta: {environment_id: "env-b", ssh: "me@beta"},
  gamma: {ssh: "gamma", check_only: true}}}' > "$tmp/linked-fleet.json"
rlog() { { date -u -d "${day} 20:00:00" +%s; cat; }; }
sa_ssh alpha 0 "$({ pe 07:00:20 th-a completed; pe 08:00:00 th-b failed; pe 10:00:00 th-a completed; pe 07:00:00 th-a running; } | rlog)"
sa_ssh me@beta 0 "$({ pe 19:00:00 th-c completed; } | rlog)"
L() { rm -f "$SA_FAKE/ssh-calls"; SA_T3_SERVICE_LOG=$slog R --transcript "$tmp/t.jsonl" --version 9.9.9 --thread pinned-1 --fleet "$tmp/linked-fleet.json" "$@" | jq -c .row.pushes_linked; }
check "each linked machine's completed and failed pushes, any thread, and the sum in off hours" \
  '{"off_hours":3,"machines":{"alpha":{"turn_end":3,"off_hours":2},"beta":{"turn_end":1,"off_hours":1}}}' "$(L --day "$day")"
check "a check-only machine is not read, and each linked one is read once by one fixed command" \
  "alpha me@beta  1" "$(cut -f1 "$SA_FAKE/ssh-calls" | sort -u | tr '\n' ' ') $(cut -f2 "$SA_FAKE/ssh-calls" | sort -u | wc -l | tr -d ' ')"
sa_ssh me@beta 255 '' 'ssh: connect to host beta port 22: Connection refused'
check "a machine that does not answer is null, never 0, and the sum counts the others" \
  '{"off_hours":2,"machines":{"alpha":{"turn_end":3,"off_hours":2},"beta":null}}' "$(L --day "$day")"
sa_ssh alpha 255 '' 'ssh: connect to host alpha port 22: Connection refused'
check "with none answering the sum is null" '{"off_hours":null,"machines":{"alpha":null,"beta":null}}' "$(L --day "$day")"
check "a fleet file with no linked machine has no pushes_linked" null "$(P --day "$day" >/dev/null; SA_T3_SERVICE_LOG=$slog R --transcript "$tmp/t.jsonl" --version 9.9.9 --thread pinned-1 --fleet "$tmp/fleet.json" --day "$day" | jq -c .row.pushes_linked)"

finish
