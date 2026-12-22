#!/usr/bin/env bash
# Two runs of one identity racing `manage-issue take --fresh` (#1485). Both read
# the issue unassigned and both assign, which the assignee cannot tell apart, so
# the claim comment's per-run nonce decides: one answers `taken`, the other
# `held`, and the loser's `release` cannot unassign the winner. The adapter here
# keeps state in files, which the Host fake's fixture sequences cannot, so two
# processes see each other's writes; its assign sleeps, so both runs read the
# issue before either assigns. The tracker spells the login in its own case
# (`Me@Contoso.com`) while the identity read is lower case, as `az` and Azure
# DevOps can: the claim is still this identity's, never `contested`.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/manage-issue.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
export SHIP_FAKE=$work/fake ST=$work/state SHIP_HOST_ADAPTER=$work/adapter.sh
mkdir -p "$SHIP_FAKE" "$ST"
cat > "$SHIP_HOST_ADAPTER" <<ADAPTER
source $PWD/tests/host-fake.sh
host_identity() { printf 'me@contoso.com'; }
host_issue_get() { jq -n --slurpfile a "\$ST/assignees" '{number: 7, state: "open", assignees: \$a, labels: []}'; }
# Renamed into place: a redirect empties the file before it writes, and the other
# run's read-back in that gap is a claim that "did not land".
host_issue_assign() {
  sleep 1
  printf '"Me@Contoso.com"\n' > "\$ST/assignees.\$BASHPID" && mv "\$ST/assignees.\$BASHPID" "\$ST/assignees"
}
host_issue_unassign() { : > "\$ST/assignees"; }
host_issue_comments() { jq -s . "\$ST/comments"; }
host_issue_comment() {
  ( flock 9
    t=\$(( \$(cat "\$ST/clock") + 1 )); echo "\$t" > "\$ST/clock"
    jq -cn --arg b "\$2" --arg t "\$t" '{author: "Me@Contoso.com", body: \$b, created_at: ("2026-01-01T00:00:" + \$t + "Z"), writer: true}' >> "\$ST/comments"
  ) 9>"\$ST/lock"
}
ADAPTER

checkout() { git init -q "$work/$1" && git -C "$work/$1" remote add origin https://github.com/owner/repo.git; }
checkout a; checkout b
run() { ( cd "$work/$1" && shift && bash "$mech" "$@" 2>/dev/null ); }
reset() {
  : > "$ST/assignees"; : > "$ST/comments"; echo 10 > "$ST/clock"
  rm -f "$work"/[ab]/.git/ship-claim-7
}

# An earlier run's claim comment, before either run read the issue, is history.
reset
jq -cn --arg m "$(printf '<span data-ship=1></span>')" \
  '{author: "me@contoso.com", body: ("🤖 Claimed by a ship run (claim 0ld0): implementation in progress.\n" + $m), created_at: "2026-01-01T00:00:01Z", writer: true}' \
  > "$ST/comments"
run a 7 take --fresh > "$work/a.out" & run b 7 take --fresh > "$work/b.out" & wait
check "two concurrent fresh takes give one taken and one held" 'held taken' \
  "$(jq -r .claim "$work/a.out" "$work/b.out" | sort | paste -sd' ')"
check "both runs assigned and posted a claim, so the nonce decided" 2 \
  "$(grep -c 'Claimed by a ship run (claim [0-9a-f]*)' "$ST/comments")"
check "neither is contested by the login's case" 0 "$(cat "$work"/[ab].out | grep -c contested)"
winner=a loser=b; [ "$(jq -r .claim "$work/a.out")" = taken ] || { winner=b loser=a; }
check "the loser says another run of this identity holds it" 'held: another run of this identity holds it' \
  "$(jq -r .error "$work/$loser.out")"
check "only the winner keeps a nonce" "yes no" \
  "$([ -f "$work/$winner/.git/ship-claim-7" ] && echo yes || echo no) $([ -f "$work/$loser/.git/ship-claim-7" ] && echo yes || echo no)"

out=$(run "$loser" 7 release); rc=$?
check_rc "the loser cannot release" 1 "$rc"
check "and answers held" held "$(jq -r .claim <<<"$out")"
check "the winner's claim stands" '"Me@Contoso.com"' "$(cat "$ST/assignees")"
out=$(run "$winner" 7 release); rc=$?
check_rc "the winner releases" 0 "$rc"
check "and the claim is gone" '' "$(cat "$ST/assignees")"
check "with its nonce" no "$([ -f "$work/$winner/.git/ship-claim-7" ] && echo yes || echo no)"

# A bare take on a held issue adopts it, so a rework or resumed run in a new
# checkout can release later.
reset
printf '"Me@Contoso.com"\n' > "$ST/assignees"
out=$(run a 7 take); rc=$?
check_rc "a bare take on a held issue answers held" 0 "$rc"
check "and adopts the claim with a nonce" yes "$([ -f "$work/a/.git/ship-claim-7" ] && echo yes || echo no)"
out=$(run a 7 release); rc=$?
check_rc "the adopting checkout releases" 0 "$rc"

# Two takes from one checkout share its nonce file: the loser leaves it to the
# winner, and the winner releases (codex on #1516).
reset
run a 7 take --fresh > "$work/a1.out" & run a 7 take --fresh > "$work/a2.out" & wait
check "two fresh takes in one checkout give one taken and one held" 'held taken' \
  "$(jq -r .claim "$work/a1.out" "$work/a2.out" | sort | paste -sd' ')"
check "the loser withdrew its claim with a yield comment" 1 "$(grep -c 'Ship run claim yielded (claim' "$ST/comments")"
out=$(run a 7 release); rc=$?
check_rc "the checkout releases the winner's claim" 0 "$rc"
check "and the claim is gone" '' "$(cat "$ST/assignees")"

# A stale nonce, from a claim since ended, does not release a newer claim
# another checkout of this identity holds (codex on #1516).
reset
echo 5ca1e0 > "$work/a/.git/ship-claim-7"
out=$(run b 7 take --fresh); rc=$?
check_rc "another checkout claims the issue" 0 "$rc"
out=$(run a 7 release); rc=$?
check_rc "the stale checkout cannot release it" 1 "$rc"
check "and answers held" held "$(jq -r .claim <<<"$out")"
check "the newer claim stands" '"Me@Contoso.com"' "$(cat "$ST/assignees")"

finish
