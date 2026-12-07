#!/usr/bin/env bash
# super-agent's `setup` and the owner's working hours: it proposes `work_hours`
# beside `work_week` (the owner's value wins), refuses a bad one by name, and
# warns, never fails, when T3 Connect is not publishing agent activity.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/super-agent-setup-lib.sh
reset() {
  rm -f "$fleet" "$SA_FAKE/calls" "$SA_FAKE/environments.json" "$SA_FAKE/gh-auth.json" "$SA_FAKE/publish"
  sa_machine laptop 12 32768 "A GPU"
  sa_provider claude 0 "$claude_ok"; sa_provider codex 0 "$codex_ok"; sa_provider agy 0 "$agy_ok"
  sa_environments '[]'; sa_github alice
}
publish_warnings() { jq -c '[.warnings[] | select(test("Publish agent activity|connect status"))]' <<<"$1"; }

reset
out=$(P --name laptop)
check "the work hours are proposed 09:00-18:00" '09:00-18:00' "$(jq -r .fleet.work_hours <<<"$out")"
check "publishing on is no warning" '[]' "$(publish_warnings "$out")"

S --name laptop --write >/dev/null
jq '.work_hours = "08:30-17:00"' "$fleet" > "$tmp/edited.json" && mv "$tmp/edited.json" "$fleet"
check "the owner's work hours survive a re-run" '08:30-17:00' "$(S --name laptop --write | jq -r .fleet.work_hours)"

for bad in '{"work_hours":"9-18"}' '{"work_hours":"18:00-09:00"}' '{"work_hours":5}'; do
  printf '%s\n' "$bad" > "$fleet"
  out=$(S --name laptop --write 2>/dev/null); rc=$?
  check_rc "a fleet file shaped $bad exits 2" 2 "$rc"
  check "it names the file and work_hours" true "$(jq --arg f "$fleet" '.error | startswith($f) and contains("work_hours")' <<<"$out")"
  check "and is left alone: $bad" "$bad" "$(cat "$fleet")"
done

reset
echo disabled > "$SA_FAKE/publish"
out=$(TZ=UTC SA_NOW=$(date -u -d 'Mon 2026-11-23 13:50' +%s) P --name laptop); rc=$?
check_rc "publishing off does not fail setup" 0 "$rc"
check "it is one warning: the phone gets nothing, and the fix" '1 true true' \
  "$(jq -r '.[0] as $w | "\(length) \($w | contains("phone")) \($w | contains("t3 connect publish"))"' <<<"$(publish_warnings "$out")")"
# in off hours the posture switched publishing off on purpose: no warning then
# (Mon 2026-11-23 is a Monday; no fleet file, so Mon to Fri 09:00-18:00)
reset
echo disabled > "$SA_FAKE/publish"
check "off hours with publishing disabled is no warning" '[]' \
  "$(publish_warnings "$(TZ=UTC SA_NOW=$(date -u -d 'Mon 2026-11-23 22:00' +%s) P --name laptop)")"
check "work hours with publishing disabled is the warning" 1 \
  "$(jq length <<<"$(publish_warnings "$(TZ=UTC SA_NOW=$(date -u -d 'Mon 2026-11-23 13:50' +%s) P --name laptop)")")"
reset
out=$(SA_T3_STATUS_RC=1 P --name laptop); rc=$?
check_rc "a failing t3 connect status does not fail setup" 0 "$rc"
check "it is one warning naming the command" 1 "$(jq 'length' <<<"$(publish_warnings "$out")")"

finish
