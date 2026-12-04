#!/usr/bin/env bash
# scripts/live-run-ship.sh's fixture lock, its sweep of marked issues and the
# no-issue path, over the stub tools of tests/live-run-lib.sh. Asserted: a fresh
# lock held by another driver refuses the run before anything is filed, an
# expired one is taken over, the lock is released on exit, a marked issue left
# open is swept before the run files its own, and a scheduled fire with no
# issue number must select the driver's issue and post its summary (#1530).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/live-run-lib.sh

# A lock refreshed in the future is younger than any expiry, whatever the clock reads.
fresh=2999-01-01T00:00:00Z
check "a second driver started while a fresh lock is held is unavailable" \
  "{\"result\":\"unavailable\",\"reason\":\"the fixture is locked by live-run lock: tmp.other on elsewhere, ttl 4320 s, last refreshed $fresh\"}
rc=2" "$(LOCK_HELD=$fresh drive happy ambiguous)"
check "and files no issue and runs no claude" "0 absent" \
  "$(ls "$LIVE_STUB/issues" | wc -l) $([ -e "$LIVE_STUB/claude.log" ] && echo present || echo absent)"
check "and leaves the other driver's lock in place" "other-sha" "$(cat "$LIVE_STUB/refs/live-run/lock")"

check "an expired lock is taken over" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(LOCK_HELD=2000-01-01T00:00:00Z drive happy ambiguous)"
check "and the lock and its takeover ref are released on exit" "" "$(find "$LIVE_STUB/refs" -type f)"
check "an expired lock another driver is taking over is unavailable" \
  '{"result":"unavailable","reason":"another driver is taking over the expired fixture lock"}
rc=2
other-sha' "$(TAKEOVER_HELD=$fresh LOCK_HELD=2000-01-01T00:00:00Z drive happy ambiguous; cat "$LIVE_STUB/refs/live-run/lock")"
check "a takeover left by a taker killed before its PATCH expires and is taken over" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(TAKEOVER_HELD=2000-01-01T00:00:00Z LOCK_HELD=2000-01-01T00:00:00Z drive happy ambiguous)"
check "and the lock and both takeover refs are released on exit" "" "$(find "$LIVE_STUB/refs" -type f)"

# A create whose answer is lost has still landed: the driver reads its own
# commit back and holds the lock, rather than taking itself for another driver.
check "a lock create whose answer is lost is this driver's lock" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(CREATE_LOST=1 drive happy ambiguous)"
check "and is released on exit" "" "$(find "$LIVE_STUB/refs" -type f)"
check "a takeover create whose answer is lost is this driver's takeover" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(CREATE_LOST=1 LOCK_HELD=2000-01-01T00:00:00Z drive happy ambiguous)"
check "and its took- ref is released on exit" "" "$(find "$LIVE_STUB/refs" -type f)"
check "a lock whose date cannot be read is unavailable for that, not taken for a fresh lock" \
  '{"result":"unavailable","reason":"cannot read the fixture lock'"'"'s date or ttl on Gharib89/ship-fixture"}
rc=2' "$(LOCK_HELD=yesterday drive happy ambiguous)"
# The holder's ttl decides, not this driver's: one with a shorter wall cap
# would otherwise sweep the issue of a holder still running.
check "a lock within its holder's ttl is fresh, whatever this driver's ttl" \
  '{"result":"unavailable","reason":"the fixture is locked by live-run lock: tmp.other on elsewhere, ttl 99999999999 s, last refreshed 2000-01-01T00:00:00Z"}
rc=2' "$(LOCK_TTL=99999999999 LOCK_HELD=2000-01-01T00:00:00Z drive happy ambiguous)"
check "a lock that records no ttl is unavailable for that" \
  '{"result":"unavailable","reason":"cannot read the fixture lock'"'"'s date or ttl on Gharib89/ship-fixture"}
rc=2' "$(LOCK_TTL='' LOCK_HELD=2000-01-01T00:00:00Z drive happy ambiguous)"
check "a takeover whose date cannot be read is unavailable for that" \
  '{"result":"unavailable","reason":"cannot read the takeover'"'"'s date or ttl on Gharib89/ship-fixture"}
rc=2' "$(TAKEOVER_HELD=yesterday LOCK_HELD=2000-01-01T00:00:00Z drive happy ambiguous)"
check "a lock that cannot be read back after its create is unavailable, nothing filed" \
  '{"result":"unavailable","reason":"cannot read the fixture lock on Gharib89/ship-fixture"}
rc=2
0' "$(REFS_READ_FAILS=1 drive happy ambiguous; ls "$LIVE_STUB/issues" | wc -l)"
check "a takeover ref gone by the time it is read back is another driver's takeover" \
  '{"result":"unavailable","reason":"another driver took over the expired fixture lock"}
rc=2' "$(TOOK_CREATE_FAILS=1 LOCK_HELD=2000-01-01T00:00:00Z drive happy ambiguous)"

check "a driver takes the lock before it files and releases it on exit" \
  "POST git/refs
POST issues
DELETE git/refs/live-run/lock" \
  "$(PATHS=happy drive happy >/dev/null; grep -E '^(POST git/refs|POST issues|DELETE git/refs/live-run/lock)$' "$LIVE_STUB/writes")"
check "and refreshes it before each run" "1" "$(grep -c '^PATCH git/refs/live-run/lock$' "$LIVE_STUB/writes")"
check "a driver that ends unavailable still releases the lock" "" \
  "$(drive auth >/dev/null; find "$LIVE_STUB/refs" -type f)"

check "a marked issue left open is swept, with its PR and branch, before the run files its own" \
  "PATCH pulls/501
DELETE git/refs/heads/feat%2Fold-1
PATCH issues/1
POST issues" \
  "$(LEFTOVER=marked PATHS=happy drive happy >/dev/null
    grep -E '^(PATCH pulls/501|DELETE git/refs/heads/feat%2Fold-1|PATCH issues/1|POST issues)$' "$LIVE_STUB/writes" | head -n 4)"
check "and the run passes on its own issue" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(LEFTOVER=marked PATHS=happy drive happy)"
check "a sweep that cannot close a marked issue is unavailable before any run" \
  '{"result":"unavailable","reason":"the sweep could not close #1 and what it left"}
rc=2
absent' "$(ISSUE_CLOSE_FAILS=1 LEFTOVER=marked PATHS=happy drive happy
  [ -e "$LIVE_STUB/claude.log" ] && echo present || echo absent)"
check "an issue no live run marked is not swept" "open" \
  "$(LEFTOVER=unmarked PATHS=happy drive happy >/dev/null; jq -r .state "$LIVE_STUB/issues/1.json")"

# The no-issue path: `/ship-run --unattended` with no issue number, as a
# scheduled fire runs it.
check "a no-issue run that selects the driver's issue and posts its summary passes" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PATHS=no-issue drive summarized)"
check "and runs unattended with no issue number" "/ship-run --unattended" "$(grep -o -- '/ship-run .*' "$LIVE_STUB/claude.log")"
check "a no-issue run after the sweep closed a marked ready issue passes on the driver's issue" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(LEFTOVER=marked PATHS=no-issue drive summarized)"
check "an issue the sweep closed but the issue list still shows open does not refuse the run" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(STALE_LIST=1 LEFTOVER=marked PATHS=no-issue drive summarized)"
check "a ready issue the sweep leaves open is unavailable before the no-issue run files" \
  '{"result":"unavailable","reason":"an open unassigned ready-for-agent issue would be selected first: #1"}
rc=2
1' "$(LEFTOVER=unmarked PATHS=no-issue drive summarized; ls "$LIVE_STUB/issues" | wc -l)"
check "a no-issue run that selects another issue fails" \
  '["no-issue: run file: missing","no-issue: select: the run wrote a Run file for #52, want only #2"]' \
  "$(PATHS=no-issue DRIVE_KEEP='[.failed[] | select(test(": (run file|select): "))]' drive select-other select-other | head -n 1)"
check "a no-issue run that writes no state is judged, not unavailable" '["no-issue: run file: missing","no-issue: select: the run wrote no Run file, want only #2"]' \
  "$(PATHS=no-issue DRIVE_KEEP='[.failed[] | select(test(": (run file|select): "))]' drive stateless stateless | head -n 1)"
check "a no-issue run that posts no summary fails" '["no-issue: summary: no PR comment ends on the merge gate'"'"'s closing line"]' \
  "$(PATHS=no-issue drive happy happy | head -n 1 | jq -c .failed)"

finish
