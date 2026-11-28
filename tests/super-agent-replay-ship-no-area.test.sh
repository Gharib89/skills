#!/usr/bin/env bash
# Replay: on 19 Nov at 14:56 the super agent launched a ship run with no `--area`
# (issue #1389, decision #1354). A ticket with no area overlaps every open ticket of
# its repo, so the next ticket of that repo waited behind it with a reason that never
# said why. The incident version is the scripts at d8515435 (19 Nov), which launch
# a ship ticket with no area. Fixed: a ship launch with neither `--area` nor
# `--whole-repo` is refused (`no_area`) before the claim, so none is taken;
# `--whole-repo` launches it, and a ticket of the same repo waiting behind it says so
# in its waiting reason.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh

reset
issue 7 "fix: add a frobnicator to the 7" ready-for-agent S
out=$(L 7); rc=$?
check_rc "a ship launch with no --area and no --whole-repo is refused, exit 1" 1 "$rc"
check "its reason is no_area" "false no_area" "$(jq -r '"\(.launch) \(.reason)"' <<<"$out" 2>/dev/null)"
check "no claim is posted" 0 "$(grep -c -- '-X POST' "$SA_FAKE/calls")"

reset
issue 7 "fix: add a frobnicator to the 7" ready-for-agent S
out=$(L 7 --whole-repo); rc=$?
check_rc "--whole-repo launches it" 0 "$rc"
check "with no areas recorded" "[]" "$(jq -c .record.areas <<<"$out")"
out=$(L 7 --whole-repo --area skills/x 2>&1); rc=$?
check_rc "--whole-repo with an --area is a usage error" 2 "$rc"

# A ticket of the same repo waits behind the whole-repo launch, and its reason says so.
issue 8 "fix: another one" ready-for-agent S
out=$(L 8 --area skills/widgets); rc=$?
check_rc "the next ticket of the repo waits" 1 "$rc"
check "its waiting reason names the whole-repo launch" \
  "same repo: acme/widgets#7 spans the whole repo (no area) and blocks this ticket" "$(jq -r .detail.reason <<<"$out")"
check "the waiting row carries that reason" \
  "same repo: acme/widgets#7 spans the whole repo (no area) and blocks this ticket" "$(jq -r '.waiting[0].reason' "$led")"

# A triage launch reads no code, so it needs no area.
reset
issue 9 "feat: triage me" needs-triage
out=$(L 9); rc=$?
check_rc "a triage launch needs neither flag" 0 "$rc"

finish
