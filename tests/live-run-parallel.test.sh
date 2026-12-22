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
stub_sessions() { # -> the pid of each hung session of this test's drives
  local p
  for p in $(pgrep -f 'sleep 60'); do [[ $(readlink "/proc/$p/cwd") != "$TMPDIR"/* ]] || echo "$p"; done
}
left() {
  printf '%s issues, %s PRs, %s branches, %s refs, %s sessions, %s folders\n' \
    "$(jq -s '[.[] | select(.state == "open")] | length' "$LIVE_STUB"/issues/*.json)" \
    "$(jq '[.[] | select(.state == "open")] | length' "$LIVE_STUB/pulls.json")" \
    "$(wc -l < "$LIVE_STUB/branches")" "$(find "$LIVE_STUB/refs" -type f | wc -l)" \
    "$(stub_sessions | wc -l)" "$(find "$TMPDIR" -mindepth 1 -maxdepth 1 | wc -l)"
}
nothing='0 issues, 0 PRs, 0 branches, 0 refs, 0 sessions, 0 folders'
# The issues' opens and closes, in order.
order() { sed -n 's|^POST issues$|open|p; s|^PATCH issues/|close |p' "$LIVE_STUB/writes" | paste -sd ' '; }

plays happy-1=meet:happy merge-policy-1=meet:happy
check "two paths run side by side" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PARALLEL=2 PATHS=happy,merge-policy drive)"
check "and leave nothing" "$nothing" "$(left)"
check "and the lock is refreshed once for each, then released after both closed" "2 DELETE git/refs/live-run/lock" \
  "$(grep -c '^PATCH git/refs/live-run/lock$' "$LIVE_STUB/writes") $(tail -n 1 "$LIVE_STUB/writes")"
plays happy-1=happy merge-policy-1=happy
check "a cap of 1 runs them one after another, in the order named" "open close 1 open close 2" \
  "$(PARALLEL=1 PATHS=happy,merge-policy drive >/dev/null; order)"
plays happy-1=meet:happy merge-policy-1=meet:happy
check "the default cap runs paths side by side, and so does the highest" "pass pass" \
  "$(for cap in '' 99; do PARALLEL=$cap PATHS=happy,merge-policy DRIVE_KEEP=.result drive | head -n 1 | tr -d '"'; done | paste -sd ' ')"
plays happy-1=meet:happy merge-policy-1=meet:happy red-1=red-stops
check "a cap of 2 holds a third path until one ends" "open open close" \
  "$(PARALLEL=2 PATHS=happy,merge-policy,red drive >/dev/null; order | cut -d ' ' -f 1-3)"

plays happy-1=meet:happy-skips-gate happy-2=happy-skips-gate ambiguous-1=meet:ambiguous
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
  if [ -n "${WORKER:-}" ]; then pkill "-$DRIVER_SIGNAL" -P "$pid" # its worker, not the driver
  else kill -s "$DRIVER_SIGNAL" "$pid"; fi
  # A second one lands in the cleanup, whose host calls take longer than this.
  [ -z "${TWICE:-}" ] || { sleep 0.1; kill -s "$DRIVER_SIGNAL" "$pid"; }
  wait "$pid"
}
for s in INT TERM; do
  check "an interrupt ($s) ends the driver with no result line" "rc=2" "$(interrupted "$s")"
  check "and both running paths are stopped and leave nothing ($s)" "$nothing" "$(left)"
  check "each with its PR opened before the stop ($s)" "2" "$(jq length "$LIVE_STUB/pulls.json")"
done

check "a second interrupt during the cleanup does not cut it" "rc=2
$nothing" "$(TWICE=1 interrupted TERM; left)"

plays happy-1=hang
check "a worker killed before its cleanup is unavailable, the lock left to expire" \
  '{"result":"unavailable","reason":"the happy attempt ended with no result (exit none)"}
rc=2
1' "$(HUNG=1 WORKER=1 DRIVER_SIGNAL=KILL PATHS=happy drive; find "$LIVE_STUB/refs" -type f | wc -l)"
stub_sessions | xargs -r kill
check "a worker stopped alone cleans up, so the lock is released" \
  '{"result":"unavailable","reason":"the happy attempt ended with no result (exit 2)"}
rc=2
'"$nothing" "$(HUNG=1 WORKER=1 DRIVER_SIGNAL=TERM PATHS=happy drive; left)"
plays happy-1=auth
check "a worker killed in its cleanup, its result out, leaves the lock to expire" \
  '{"result":"unavailable","reason":"claude -p failed"}
rc=2
1' "$(KILL_ON_CLOSE=1 PATHS=happy drive; find "$LIVE_STUB/refs" -type f | wc -l)"

plays compaction-1=hang
check "an interrupted compaction run, one stream-json process, leaves nothing" "rc=2
$nothing" "$(HUNG=1 DRIVER_SIGNAL=TERM PATHS=compaction drive; left)"

plays no-issue-1=summarized happy-1=meet:happy merge-policy-1=meet:happy
check "no-issue runs last and alone, wherever it is named" '{"result":"pass","failed":[],"retried":[]}
rc=0
close open close 3' "$(PARALLEL=3 PATHS=no-issue,happy,merge-policy drive; order | awk '{print $(NF-4), $(NF-2), $(NF-1), $NF}')"
plays happy-1=happy
check "audit runs after the others, beside none" "open close 1 open close 2" \
  "$(PARALLEL=3 PATHS=audit,happy drive audit-gate audit-merges >/dev/null; order)"
check "a reset of main the host refused once is tried again before the worker ends" "2" \
  "$(MAIN_RESET_FAILS=1 PATHS=audit drive audit-gate audit-merges >/dev/null; grep -c '^PATCH git/refs/heads/main$' "$LIVE_STUB/writes")"
check "and where the audit ends unavailable" "2" \
  "$(MAIN_RESET_FAILS=1 PATHS=audit drive audit-gate auth >/dev/null; grep -c '^PATCH git/refs/heads/main$' "$LIVE_STUB/writes")"
check "one refused twice fails the run" '{"result":"fail","failed":["audit: cleanup: main not put back on the seed"]}
rc=1' "$(MAIN_RESET_FAILS=2 PATHS=audit DRIVE_KEEP='{result, failed}' drive audit-gate audit-merges audit-gate audit-merges)"
plays happy-1=happy no-issue-1=summarized
check "and no-issue after audit" "pass open close 1 open close 2 open close 3 /ship-run --unattended" \
  "$(PARALLEL=3 PATHS=no-issue,audit,happy DRIVE_KEEP=.result drive audit-gate audit-merges | head -n 1 | tr -d '"') $(order) $(tail -n 1 "$LIVE_STUB/claude.log" | grep -o -- '/ship-run .*')"

# An issue whose create lost its answer, behind the issue and PR of 16 attempts
# (eight paths, each run twice), which GitHub lists together.
for n in $(seq 33); do
  jq -n --argjson n "$n" --arg b "$([ "$n" -gt 1 ] || echo '<!-- live-run: mine -->')" '{number: $n, body: $b, state: "open"}' > "$LIVE_STUB/issues/$n.json"
done
check "an issue is found by its marker behind every other path's issues and PRs" "1" \
  "$(source scripts/live-run-ship.d/host.sh; repo=o/r mark='<!-- live-run: mine -->'; marked_issue)"

for bad in 0 x -1 100 99999999999999999999; do
  check "a cap of $bad is unavailable before any run" "{\"result\":\"unavailable\",\"reason\":\"LIVE_RUN_PARALLEL is not a number from 1 to 99: $bad\"}
rc=2" "$(PARALLEL=$bad drive)"
done
for none in ',' ' ' ', '; do
  check "no path named ('$none') is unavailable before any run" '{"result":"unavailable","reason":"no path in LIVE_RUN_PATHS"}
rc=2' "$(PATHS=$none drive)"
done
plays happy-1=happy no-issue-1=summarized
check "a space after a comma drops no path" "open close 1 open close 2" "$(PATHS='happy, no-issue' drive >/dev/null; order)"
check "a path named twice is unavailable before any run" '{"result":"unavailable","reason":"a path named twice in LIVE_RUN_PATHS: happy,red,happy"}
rc=2' "$(PATHS=happy,red,happy drive)"

# Codex writes its own trust entry into the user's config.toml at each start, so
# its paths run one at a time whatever the cap says.
mkdir -p "$CODEX_HOME" && printf '[projects."/kept"]\ntrust_level = "trusted"\n' > "$CODEX_HOME/config.toml"
cp "$CODEX_HOME/config.toml" "$T/config.before"
plays happy-1=happy merge-policy-1=happy
check "codex paths run one at a time whatever the cap" "open close 1 open close 2" \
  "$(LIVE_RUN_RUNTIME=codex PARALLEL=3 PATHS=happy,merge-policy drive >/dev/null; order)"
check "saying the cap is ignored" "live-run: LIVE_RUN_PARALLEL=3 ignored, codex paths run one at a time" \
  "$(LIVE_RUN_RUNTIME=codex LIVE_RUN_PARALLEL=3 LIVE_RUN_PATHS=head-moved bash scripts/live-run-ship.sh "$PWD" 2>&1 >/dev/null | grep LIVE_RUN)"
check "and leave the user's config unchanged" "" "$(diff "$T/config.before" "$CODEX_HOME/config.toml")"
plays happy-1=hang
check "an interrupted codex path ends the driver" "rc=2" \
  "$(LIVE_RUN_RUNTIME=codex HUNG=1 DRIVER_SIGNAL=TERM PATHS=happy drive)"
check "and leaves nothing, the user's config unchanged" "$nothing" "$(left; diff "$T/config.before" "$CODEX_HOME/config.toml")"

finish
