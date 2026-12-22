#!/usr/bin/env bash
# Fixture state seeded on the fake host of tests/live-run-lib.sh before a drive:
# an issue an earlier run left open, and the fixture lock held by another
# driver; and failed_of, which reads a drive's answer. Sourced by
# tests/live-run-lib.sh, never run.
# A fixture issue left open by an earlier run, #1 with a PR closing it and its
# branch: marked as a live run marks its issues (LEFTOVER=marked), or a ready
# issue no live run filed (LEFTOVER=unmarked).
leftover() {
  local body='Left by a killed run.'
  [ "$1" != marked ] || body="<!-- live-run: tmp.old-happy-1 -->"$'\n'"$body"
  jq -n --arg b "$body" '{number: 1, title: "old", body: $b, labels: [{name: "ready-for-agent"}], state: "open", assignees: []}' \
    > "$LIVE_STUB/issues/1.json"
  [ "$1" != marked ] || { jq -n '[{number: 501, state: "open", head: {ref: "feat/old-1"}, body: "Closes #1"}]' > "$LIVE_STUB/pulls.json"
    echo feat/old-1 > "$LIVE_STUB/branches"; }
}
# The fixture state and host faults a drive's environment names: LEFTOVER,
# LOCK_HELD and TAKEOVER_HELD seed state, PLAYS the plays by path (`<path>-<attempt>=<play> ...`); the rest make one host call fail or lag.
host_hooks() {
  local p
  mkdir -p "$LIVE_STUB/plays"
  for p in ${PLAYS:-}; do echo "${p#*=}" > "$LIVE_STUB/plays/${p%%=*}"; done
  [ -z "${LEFTOVER:-}" ] || leftover "$LEFTOVER"
  [ -z "${LOCK_HELD:-}" ] || lock_held "$LOCK_HELD"
  [ -z "${TAKEOVER_HELD:-}" ] || took_held "$TAKEOVER_HELD"
  [ -z "${CREATE_LOST:-}" ] || touch "$LIVE_STUB/create-lost"
  [ -z "${STALE_LIST:-}" ] || touch "$LIVE_STUB/stale-list"
  [ -z "${REFS_READ_FAILS:-}" ] || touch "$LIVE_STUB/refs-read-fails"
  [ -z "${TOOK_CREATE_FAILS:-}" ] || touch "$LIVE_STUB/took-create-fails"
  [ -z "${MAIN_RESET_FAILS:-}" ] || seq "$MAIN_RESET_FAILS" > "$LIVE_STUB/main-reset-fails"
  [ -z "${KILL_ON_CLOSE:-}" ] || touch "$LIVE_STUB/kill-on-close"
  [ -z "${ISSUE_CLOSE_FAILS:-}" ] || touch "$LIVE_STUB/issue-close-fails"
}
# The fixture lock held by another driver, last refreshed at <date>, its ttl
# LOCK_TTL (4320 s; empty: none recorded).
lock_held() {
  local m="live-run lock: tmp.other on elsewhere" t=${LOCK_TTL-4320}
  [ -z "$t" ] || m+=", ttl $t s"
  mkdir -p "$LIVE_STUB/refs/live-run"; echo other-sha > "$LIVE_STUB/refs/live-run/lock"
  jq -n --arg d "$1" --arg m "$m" '{sha: "other-sha", message: $m, committer: {date: $d}}' \
    > "$LIVE_STUB/commits/other-sha.json"
}
# Another driver's takeover of that lock, its took- ref created at <date>: under
# way while fresh, left by a taker killed before its PATCH once expired.
took_held() {
  echo taker-sha > "$LIVE_STUB/refs/live-run/took-other-sha"
  jq -n --arg d "$1" '{sha: "taker-sha", message: "live-run lock: tmp.taker on elsewhere, ttl 4320 s", committer: {date: $d}}' \
    > "$LIVE_STUB/commits/taker-sha.json"
}
# On drive's output: its answer's .failed. An answer with none, `unavailable`
# or no JSON, is printed whole with the driver's stderr, so a case that fails on
# it shows why (#1712).
failed_of() {
  local out; out=$(cat)
  jq -ce '.failed // empty' <<<"${out%%$'\n'*}" 2>/dev/null || { printf '%s\n' "$out"; cat "$LIVE_STUB/drive.err"; }
}
