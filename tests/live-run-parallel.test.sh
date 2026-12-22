#!/usr/bin/env bash
# scripts/live-run-ship.sh's paths side by side (#1691), over the stub tools of
# tests/live-run-lib.sh. Asserted: the cap, which paths run alone, a failing path
# beside a passing one, and that an `unavailable` from one of several running
# paths, or an interrupt, stops the others and leaves no open issue, PR, branch
# or lock. Each path's play is its own file, since the order is not fixed.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/live-run-lib.sh

plays() { PLAYS=$*; } # <path>-<attempt>=<play>...: for the drives after it
# What a run left on the fixture: open issues, open PRs, branches, lock refs,
# the runtime sessions still running, and the drivers' own folders.
export TMPDIR=$T/tmp
mkdir -p "$TMPDIR"
left() {
  local sessions
  sessions=$(pgrep -f "sleep 60" | while read -r p; do readlink "/proc/$p/cwd"; done)
  printf '%s issues, %s PRs, %s branches, %s refs, %s sessions, %s folders\n' \
    "$(jq -s '[.[] | select(.state == "open")] | length' "$LIVE_STUB"/issues/*.json)" \
    "$(jq '[.[] | select(.state == "open")] | length' "$LIVE_STUB/pulls.json")" \
    "$(wc -l < "$LIVE_STUB/branches")" "$(find "$LIVE_STUB/refs" -type f | wc -l)" \
    "$(grep -cF "$TMPDIR" <<<"$sessions")" "$(find "$TMPDIR" -mindepth 1 -maxdepth 1 | wc -l)"
}
nothing='0 issues, 0 PRs, 0 branches, 0 refs, 0 sessions, 0 folders'
# The issues' opens and closes, in order.
order() { sed -n 's|^POST issues$|open|p; s|^PATCH issues/|close |p' "$LIVE_STUB/writes" | paste -sd ' '; }

plays happy-1=meet merge-policy-1=meet
check "two paths run side by side" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PARALLEL=2 PATHS=happy,merge-policy drive)"
check "and leave nothing" "$nothing" "$(left)"
check "and the lock is refreshed once for each, then released after both closed" "2 DELETE git/refs/live-run/lock" \
  "$(grep -c '^PATCH git/refs/live-run/lock$' "$LIVE_STUB/writes") $(tail -n 1 "$LIVE_STUB/writes")"
plays happy-1=happy merge-policy-1=happy
check "a cap of 1 runs them one after another, in the order named" "open close 1 open close 2" \
  "$(PARALLEL=1 PATHS=happy,merge-policy drive >/dev/null; order)"
plays happy-1=meet merge-policy-1=meet red-1=red-stops
check "a cap of 2 holds a third path until one ends" "open open close" \
  "$(PARALLEL=2 PATHS=happy,merge-policy,red drive >/dev/null; order | cut -d ' ' -f 1-3)"

plays happy-1=happy-skips-gate happy-2=happy-skips-gate ambiguous-1=ambiguous
check "a path failing beside a passing one fails alone, its retry run and its runs in the order named" \
  '{"result":"fail","failed":["happy"],"runs":["happy 1","happy 2","ambiguous 1"]}
rc=1' "$(PARALLEL=2 PATHS=happy,ambiguous DRIVE_KEEP='{result, failed: ([.failed[] | sub(":.*"; "")] | unique), runs: [.runs[] | "\(.path) \(.attempt)"]}' drive)"
check "and leaves nothing" "$nothing" "$(left)"

plays happy-1=hang merge-policy-1=after-hang
check "unavailable from one of two running paths is the driver's one result" '{"result":"unavailable","reason":"claude -p failed"}
rc=2' "$(PARALLEL=2 PATHS=happy,merge-policy drive)"
check "and the other is stopped and leaves nothing" "$nothing" "$(left)"
check "with its PR opened before the stop" "1" "$(jq length "$LIVE_STUB/pulls.json")"

# <signal>: sent to the driver once both sessions hang, each with its PR open.
interrupted() {
  plays happy-1=hang merge-policy-1=hang
  DRIVER_SIGNAL=$1 PARALLEL=2 PATHS=happy,merge-policy drive
}
# Stands in for `bash` in drive's launch alone, signalling the driver once HUNG
# (default 2) sessions hang. INT is reset to its default first: a background job
# starts with it ignored.
bash() {
  local pid _
  [ -n "${DRIVER_SIGNAL:-}" ] && [ "$1" = scripts/live-run-ship.sh ] || { command bash "$@"; return; }
  env --default-signal=INT bash "$@" &
  pid=$!
  for _ in $(seq 150); do [ "$(find "$LIVE_STUB" -name 'hung-*' | wc -l)" -lt "${HUNG:-2}" ] || break; sleep 0.1; done
  kill -s "$DRIVER_SIGNAL" "$pid"
  wait "$pid"
}
for s in INT TERM; do
  check "an interrupt ($s) ends the driver with no result line" "rc=2" "$(interrupted "$s")"
  check "and both running paths are stopped and leave nothing ($s)" "$nothing" "$(left)"
  check "each with its PR opened before the stop ($s)" "2" "$(jq length "$LIVE_STUB/pulls.json")"
done

plays compaction-1=hang
check "an interrupted compaction run, one stream-json process, leaves nothing" "rc=2
$nothing" "$(HUNG=1 DRIVER_SIGNAL=TERM PATHS=compaction drive; left)"

plays no-issue-1=summarized happy-1=meet merge-policy-1=meet
check "no-issue runs last and alone, wherever it is named" '{"result":"pass","failed":[],"retried":[]}
rc=0
close open close 3' "$(PARALLEL=3 PATHS=no-issue,happy,merge-policy drive; order | awk '{print $(NF-4), $(NF-2), $(NF-1), $NF}')"
plays happy-1=happy
check "audit runs after the others, beside none" "open close 1 open close 2" \
  "$(PARALLEL=3 PATHS=audit,happy drive audit-gate audit-merges >/dev/null; order)"
plays happy-1=happy no-issue-1=summarized
check "and no-issue after audit" "pass open close 1 open close 2 open close 3 /ship-run --unattended" \
  "$(PARALLEL=3 PATHS=no-issue,audit,happy DRIVE_KEEP=.result drive audit-gate audit-merges | head -n 1 | tr -d '"') $(order) $(tail -n 1 "$LIVE_STUB/claude.log" | grep -o -- '/ship-run .*')"

for bad in 0 x -1; do
  check "a cap of $bad is unavailable before any run" "{\"result\":\"unavailable\",\"reason\":\"LIVE_RUN_PARALLEL is not a positive integer: $bad\"}
rc=2" "$(PARALLEL=$bad drive)"
done
check "a path named twice is unavailable before any run" '{"result":"unavailable","reason":"a path named twice in LIVE_RUN_PATHS: happy,red,happy"}
rc=2' "$(PATHS=happy,red,happy drive)"

# Codex writes its own trust entry into the user's config.toml at each start, so
# its paths run one at a time whatever the cap says.
mkdir -p "$CODEX_HOME" && printf '[projects."/kept"]\ntrust_level = "trusted"\n' > "$CODEX_HOME/config.toml"
cp "$CODEX_HOME/config.toml" "$T/config.before"
plays happy-1=happy merge-policy-1=happy
check "codex paths run one at a time whatever the cap" "open close 1 open close 2" \
  "$(LIVE_RUN_RUNTIME=codex PARALLEL=3 PATHS=happy,merge-policy drive >/dev/null; order)"
check "and leave the user's config unchanged" "" "$(diff "$T/config.before" "$CODEX_HOME/config.toml")"
plays happy-1=hang
check "an interrupted codex path ends the driver" "rc=2" \
  "$(LIVE_RUN_RUNTIME=codex HUNG=1 DRIVER_SIGNAL=TERM PATHS=happy drive)"
check "and leaves nothing, the user's config unchanged" "$nothing" "$(left; diff "$T/config.before" "$CODEX_HOME/config.toml")"

finish
