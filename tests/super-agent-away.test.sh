#!/usr/bin/env bash
# super-agent's `status` while the owner is away or in off hours (#1397): a held
# posture prints the away line in place of the block and stores no row, a blocking
# need raised in off hours waits for work hours, and the first digest after the owner
# is back opens with the return digest (the morning report is the same text). The clock
# is pinned with SA_NOW and TZ=UTC; Mon 2026-11-23 is a Monday, work hours 09:00-18:00.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake"
export PATH="$tmp/bin:$PATH" SA_FAKE=$tmp/fake TZ=UTC XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
led=$tmp/ledger.json post=$tmp/posture.json alerts=$tmp/needs-alerts.jsonl
repo=acme/widgets
u=https://github.com/$repo
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }
S() { bash "$s/status.sh" --ledger "$led" "$@"; }
at() { date -d "$1" +%s; }
iso() { date -d "$1" +%Y-%m-%dT%H:%M:%SZ; }
# a ledger that printed its last digest Monday 08:00, before every stretch below
stamp() { jq -c --argjson d "$(at "$1")" '.status.digest_at = $d' "$led" > "$led.t"; mv "$led.t" "$led"; }
fresh() { rm -f "$led" "$alerts" "$post"; L self th-own >/dev/null; stamp '2026-11-23 08:00'; }
opts=(--option "Relaunch on Opus: a fresh thread with the failure quoted" --option "Requeue the ticket: drop the thread")
need88() { L need $repo#88 --action "Restart widgets#88 after 3 stalls" --reason stall-cap --why "it rested 3 times" "${opts[@]}" >/dev/null; }
offer41() { L need $repo#41 --action "Close widgets#41 as a duplicate of widgets#39" --reason ask-first --why "same loss" \
  --option "Close it: with a comment" --option "Leave it open" >/dev/null; }
add() { L add --repo $repo --number "$1" --thread "t-$1" --worktree "/wt/$1" --branch "b-$1" >/dev/null; }
set_() { L set "$repo#$1" "$2" "$3" >/dev/null; }

# The ledger of an afternoon away from 13:50: 301 merged at 14:10, 303 and 305 launched
# since, 305 stalled to its cap at 14:30, 306 closed unmerged at 14:40, 304 older work.
afternoon() {
  fresh
  export SA_NOW; SA_NOW=$(at "2026-11-23 13:00")
  # `ledger add` stamps the real clock, so the launch times are written in
  for n in 301 303 304 305 306; do add $n; set_ $n launched_at "\"$(iso '2026-11-23 13:00')\""; done
  sa_stage "$led" "$repo#301" merged
  set_ 301 observed '{"gate":false,"pr":{"number":9,"state":"merged","merged_at":"'"$(iso '2026-11-23 14:10')"'"}}'
  sa_stage "$led" "$repo#303" running; set_ 303 launched_at "\"$(iso '2026-11-23 14:00')\""
  sa_stage "$led" "$repo#304" running
  sa_stage "$led" "$repo#305" at-rest; set_ 305 launched_at "\"$(iso '2026-11-23 14:20')\""
  set_ 305 stalls 3; set_ 305 rest_since "\"$(iso '2026-11-23 14:30')\""
  sa_stage "$led" "$repo#306" closed; set_ 306 settled_at "\"$(iso '2026-11-23 14:40')\""
  set_ 306 observed '{"gate":false,"pr":{"number":8,"state":"closed"}}'
  need88; offer41
}

# --- away: the away line replaces the block, and no row is stored --------------------
afternoon
jq -cn --argjson a "$(at '2026-11-23 13:50')" --argjson u "$(at '2026-11-23 16:30')" '{away: {since: $a, until: $u}}' > "$post"
SA_NOW=$(at "2026-11-23 15:00")
out=$(S)
check "away: the away line counts need you, merged, launched and failed since it began" \
  "Away since 13:50: 2 need you, 1 merged, 2 launched, 2 failed" "$(jq -r .away <<<"$out")"
check "and no block is printed" "" "$(jq -r .block <<<"$out")"
check "an away alerts the needs it raises (not quiet), as today" 2 "$(jq '.raised | length' <<<"$out")"
check "the alert log holds both" 2 "$(wc -l < "$alerts")"
check "the rows and acks stay unstored, for the return digest" null "$(jq -c '.status.rows' "$led")"
check "away with nothing counted is just the time" "Away since 14:45" \
  "$(fresh; jq -cn --argjson a "$(at '2026-11-23 14:45')" --argjson u "$(at '2026-11-23 16:30')" '{away: {since: $a, until: $u}}' > "$post"; S | jq -r .away)"

# --- off hours: a blocking need waits for work hours ----------------------------------
fresh
add 401; set_ 401 launched_at "\"$(iso '2026-11-23 20:00')\""
SA_NOW=$(at "2026-11-23 22:00"); need88
out=$(S)
check "off hours: the away line names the posture and the work end it began at" \
  "Off hours since 18:00: 1 needs you, 1 launched" "$(jq -r .away <<<"$out")"
check "a blocking need raised in off hours is not raised" "[] " "$(jq -c .raised <<<"$out") $(jq -r .block <<<"$out")"
check "its needs line is not marked alerted" null "$(jq '.needs[0].alerted' "$led")"
check "and no alert line is logged" "" "$(cat "$alerts" 2>/dev/null)"
cp "$led" "$tmp/night.json"
SA_NOW=$(at "2026-11-24 09:01")
out=$(S)
check "at the next work start it is raised, alerted, and logged" "1 alert" "$(jq '.raised | length' <<<"$out") $(jq -r .event "$alerts")"
check "and the block prints" "**Restart" "$(jq -r .block <<<"$out" | head -n1 | cut -d' ' -f1)"

# a digest in off hours (a morning report scheduled before work starts) alerts nothing either
cp "$tmp/night.json" "$led"; rm -f "$alerts"
SA_NOW=$(at "2026-11-23 22:00")
out=$(S --digest)
check "off hours: --digest raises no need" "[]" "$(jq -c .raised <<<"$out")"
check "and marks none alerted, logging nothing" "null " "$(jq '.needs[0].alerted' "$led") $(cat "$alerts" 2>/dev/null)"
SA_NOW=$(at "2026-11-24 09:01")
check "the 09:01 run then raises it, as its first alert" '[false]' "$(S | jq -c '[.raised[].reminder]')"

# --- the morning report: the digest at work start is the return digest ------------------
cp "$tmp/night.json" "$led"; rm -f "$alerts"
SA_NOW=$(( $(at "2026-11-24 09:00") + 30 ))
out=$(S --digest | jq -r .block)
check "the morning digest opens with the headline over the off hours" \
  "**Back after 15 h: 1 needs you, 1 launched.**" "$(head -n1 <<<"$out")"
check "then the open need in full" "**Restart [widgets#88]($u/issues/88) after 3 stalls?**" "$(sed -n 3p <<<"$out")"
check "then the Since section" "Since 18:00
Launched (1): [widgets#401]($u/issues/401)" "$(grep -A1 '^Since' <<<"$out")"
cp "$tmp/night.json" "$led"; jq -c 'del(.status.digest_at)' "$led" > "$led.t"; mv "$led.t" "$led"
out=$(S --digest | jq -r .block)
check "a ledger that never printed a digest has nothing to come back from: the plain digest" \
  0 "$(grep -c -e '^\*\*Back' -e '^Since' <<<"$out")"
# the morning report runs status with no --fleet: the default fleet file's hours decide
mkdir -p "$tmp/config/super-agent"
jq -n '{work_week: [1,2,3,4,5], work_hours: "08:00-17:00"}' > "$tmp/config/super-agent/fleet.json"
cp "$tmp/night.json" "$led"; rm -f "$alerts"
SA_NOW=$(( $(at "2026-11-24 08:00") + 30 ))
out=$(S --digest)
check "work hours 08:00-17:00 in the default fleet file, no --fleet: the 08:00 digest is the return digest" \
  "**Back after 15 h: 1 needs you, 1 launched.**" "$(jq -r .block <<<"$out" | head -n1)"
check "and it raises the need off hours held" 1 "$(jq '.raised | length' <<<"$out")"
rm -f "$tmp/config/super-agent/fleet.json"
cp "$tmp/night.json" "$led"; rm -f "$alerts"
out=$(S --digest --fleet "$tmp/no-fleet.json"); rc=$?
check_rc "an absent --fleet file exits 0" 0 "$rc"
check "and reads as the default hours: 08:00 is still off hours" "[]" "$(jq -c .raised <<<"$out")"
printf '{"work_hours":"9-5"}\n' > "$tmp/bad-fleet.json"
out=$(S --fleet "$tmp/bad-fleet.json" 2>/dev/null); rc=$?
check_rc "a --fleet file of the wrong shape exits 2" 2 "$rc"
check "its JSON error names the file and work_hours" true \
  "$(jq --arg f "$tmp/bad-fleet.json" '.error | startswith($f) and contains("work_hours")' <<<"$out")"

# --- the return digest: headline, needs, Since, the rest minus Merged, once -------------
afternoon
jq -cn --argjson a "$(at '2026-11-23 13:50')" --argjson b "$(at '2026-11-23 17:00')" --argjson u "$(at '2026-11-23 16:00')" \
  '{away: {since: $a, until: $u}, back: {at: $b, since: $a}}' > "$post"
SA_NOW=$(at "2026-11-23 17:05")
out=$(S --digest | jq -r .block)
check "the return digest's headline" "**Back after 3 h 10 min: 2 need you, 1 merged, 2 launched, 2 failed.**" "$(head -n1 <<<"$out")"
check "the open needs follow in full, blocking first" "**Restart [widgets#88]($u/issues/88) after 3 stalls?**
Why: it rested 3 times.
1. Relaunch on Opus (recommended): a fresh thread with the failure quoted
2. Requeue the ticket: drop the thread

Offer: Close [widgets#41]($u/issues/41) as a duplicate of widgets#39?
Why: same loss.
1. Close it (recommended): with a comment
2. Leave it open" "$(sed -n '3,11p' <<<"$out")"
check "then the Since section, a zero row left out, and the rest of the block with no Merged or Needs row" \
  "Since 13:50
Merged (1): [widgets#301]($u/issues/301) PR [9]($u/pull/9)
Launched (2): [widgets#303]($u/issues/303), [widgets#305]($u/issues/305)
Failed (2): [widgets#305]($u/issues/305) stalled 3 times, [widgets#306]($u/issues/306) PR closed unmerged

Running (3): [widgets#303]($u/issues/303) running, [widgets#304]($u/issues/304) running, [widgets#305]($u/issues/305) at rest" \
  "$(sed -n '13,$p' <<<"$out")"
check "the digest stores when it was posted" "$(at '2026-11-23 17:05')" "$(jq .status.digest_at "$led")"
check "and counts its merges as listed" '["acme/widgets#301"]' "$(jq -c .status.merged_ack "$led")"
SA_NOW=$(at "2026-11-23 17:06")
out=$(S --digest | jq -r .block)
check "a second digest is the plain digest" "0 0" "$(grep -c '^\*\*Back' <<<"$out") $(grep -c '^Since' <<<"$out")"
check "which keeps the needs first and has no Merged row now" "**Restart 0" "$(head -n1 <<<"$out" | cut -d' ' -f1) $(grep -c '^Merged' <<<"$out")"
check "a plain run after the digest still reports no change in the block" "" "$(S | jq -r .block)"

# --- a digest asked in a held posture is today's digest ----------------------------------
afternoon
jq -cn --argjson a "$(at '2026-11-23 13:50')" --argjson u "$(at '2026-11-23 16:30')" '{away: {since: $a, until: $u}}' > "$post"
SA_NOW=$(at "2026-11-23 15:00")
out=$(S --digest | jq -r .block)
check "away: --digest prints the plain digest, Merged row and all" "0 1" "$(grep -c '^\*\*Back' <<<"$out") $(grep -c '^Merged' <<<"$out")"

# --- a posture file of the wrong shape is refused by name ----------------------------------
printf '{"away":{"since":"13:50"}}\n' > "$post"
out=$(S 2>/dev/null); rc=$?
check_rc "status on a posture file of the wrong shape exits 2" 2 "$rc"
check "its JSON error names the file and the field" true "$(jq --arg f "$post" '.error | startswith($f) and contains("away")' <<<"$out")"

finish
