#!/usr/bin/env bash
# poll-pr bounds every host read by what is left of the call's cap (#1487): a
# read that outlasts it answers pending with the window's cursor, instead of
# holding the tool past the cap. The window itself is untouched: the cursor a
# cut read carries has the first call's start and deadline, and a resumed call
# keeps them.
#
# Driven over the Host fake, whose <fn>.<n>.delay makes a read slow. The cap is
# one second and the delay three, so a read that is not cut costs the call three.
# A call meant to answer runs under a five-second cap: the clock counts whole
# seconds, so under a one-second cap any call that ticks over a second pends.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/poll-pr.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
cat > "$repo/docs/agents/ship.md" <<'PROFILE'
## Reviewers

### plain

Login: claude[bot]
Trigger: on-request
Request: None.
Cap: 2
Gating: no

## Coding standards
PROFILE

since=2026-09-17T11:58:00Z
reset() {
  rm -f "${SHIP_FAKE:?}"/*
  jq -cn '{number: 7, url: "https://example.invalid/7", title: "t", body: "",
    head_sha: "deadbee", head_ref: "fix/x-7", base_ref: "main", state: "open", mergeable: "clean"}' \
    > "$SHIP_FAKE/host_pr_get.1.json"
  echo null > "$SHIP_FAKE/host_pr_reviewer_blocked.1.json"
  echo '[]' > "$SHIP_FAKE/host_pr_checks.1.json"
  echo '"someone"' > "$SHIP_FAKE/host_identity.1.json"
  # A round after the since instant, so a window that is not cut closes on it.
  jq -cn '{on_head: [], total: 1, all: [{id: "1", login: "claude[bot]", state: "comment",
    submitted_at: "2026-09-17T12:00:00Z", body: "- a finding"}]}' > "$SHIP_FAKE/host_pr_reviews.1.json"
  printf '%s\n' "$since" > "$SHIP_FAKE/host_pr_requested_at.1.json"
}
# call <flag>...: one poll-pr call under a cap of CAP seconds (1); $out, $rc
# and the call's wall time in milliseconds in $ms
call() {
  local t0 t1
  t0=$(date +%s%N) # clock-exception: elapsed bound proving a slow read is cut at the cap
  out=$(cd "$repo" && SHIP_CALL_CAP=${CAP:-1} bash "$mech" 7 --reviewer plain --interval 1 "$@" 2>/dev/null); rc=$?
  t1=$(date +%s%N) # clock-exception: elapsed bound proving a slow read is cut at the cap
  ms=$(( (t1 - t0) / 1000000 ))
}
within() { [ "$ms" -lt 2500 ] && echo true || echo false; } # a three-second read, cut near one

# A cut read of <fn>, answering pending. The first call's cursor carries
# start + timeout as its deadline, and the resumed call, the delay still on,
# carries the same one.
cut_case() { # <fn> [<flag>...: the flags the resumed call repeats]; FIRST holds the first call's own
  local fn=$1 t0 t1 c d s cur
  shift
  reset
  echo 3 > "$SHIP_FAKE/$fn.1.delay"
  t0=$(date +%s) # clock-exception: brackets the first call's own start, which the cursor carries
  # shellcheck disable=SC2086 # FIRST is a flag list, split on purpose
  call --timeout 30 $FIRST "$@"
  t1=$(date +%s) # clock-exception: brackets the first call's own start, which the cursor carries
  check_rc "a $fn read cut at the cap is exit 1" 1 "$rc"
  check "$fn: the answer is pending" pending "$(jq -r .status <<<"$out" 2>/dev/null)"
  check "$fn: with a cursor" true "$(jq '(.cursor | type) == "string" and (.cursor | length) > 0' <<<"$out" 2>/dev/null)"
  check "$fn: the call ended near the cap, not at the read's end" true "$(within)"
  cur=$(jq -r .cursor <<<"$out" 2>/dev/null)
  c=$(printf '%s' "$cur" | base64 -d 2>/dev/null)
  s=$(jq -r .start <<<"$c"); d=$(jq -r .deadline <<<"$c")
  check "$fn: the cursor's deadline is the first call's start plus its timeout" 30 "$((d - s))"
  check "$fn: and its start is the first call's" true "$([ "$s" -ge "$t0" ] && [ "$s" -le "$t1" ] && echo true || echo false)"
  call --cursor "$cur" "$@"
  check_rc "$fn: the resumed call, the read still slow, is pending again" 1 "$rc"
  check "$fn: it keeps the original deadline" "$d" "$(jq -r .cursor <<<"$out" 2>/dev/null | base64 -d 2>/dev/null | jq -r .deadline)"
  check "$fn: and the original start" "$s" "$(jq -r .cursor <<<"$out" 2>/dev/null | base64 -d 2>/dev/null | jq -r .start)"
  rm -f "$SHIP_FAKE/$fn.1.delay"
  CAP=5 call --cursor "$cur" "$@"
  check_rc "$fn: with the read quick again the window answers" 0 "$rc"
  # The brief shape carries no waited_s; its answer is done instead.
  check "$fn: the window counts from the first call's start" true \
    "$(jq --argjson s "$s" '(.waited_s // ((now | floor) - $s)) >= (now | floor) - $s - 1' <<<"$out" 2>/dev/null)"
}

FIRST="--since $since"
cut_case host_pr_get
cut_case host_pr_reviews
cut_case host_pr_threads
cut_case host_pr_checks
# The reads before the loop: no --since asks the host for the request instant,
# --brief asks for the identity.
FIRST=""
cut_case host_pr_requested_at
FIRST="--since $since --brief"
cut_case host_identity --brief

# Reads that each end inside the cap but together spend it: the read that
# starts with no time left answers pending, rather than being granted a second
# of its own past the cap, five times over.
reset
for fn in host_pr_get host_pr_checks host_pr_reviews host_pr_threads host_pr_reviewer_blocked; do
  echo 0.7 > "$SHIP_FAKE/$fn.1.delay"
done
CAP=2 call --timeout 30 --since "$since"
check_rc "a cap spent by quick reads is exit 1" 1 "$rc"
check "and answers pending" pending "$(jq -r .status <<<"$out" 2>/dev/null)"
check "before the pass's fifth read" true "$([ "$(wc -l < "$SHIP_FAKE/calls")" -lt 5 ] && echo true || echo false)"

# A nap that sleeps out the cap pends as it wakes, carrying the pass it held: a
# check still running. Pending at the next pass's first read instead would
# answer the blank snapshot, with no checks at all.
reset
echo '[{"name": "ci", "state": "pending"}]' > "$SHIP_FAKE/host_pr_checks.1.json"
jq -cn '{on_head: [], total: 0, all: []}' > "$SHIP_FAKE/host_pr_reviews.1.json"
CAP=2 call --timeout 30 --since "$since" --interval 5
check_rc "a nap that spends the cap is exit 1" 1 "$rc"
check "the pending answer carries the pass the nap held" ci "$(jq -r '[.checks[].name] | join(" ")' <<<"$out" 2>/dev/null)"

# The same read at no delay is not cut: the call answers, with no status.
reset
CAP=5 call --timeout 30 --since "$since"
check_rc "a quick read set is not cut" 0 "$rc"
check "and carries no status" false "$(jq 'has("status")' <<<"$out" 2>/dev/null)"

finish
