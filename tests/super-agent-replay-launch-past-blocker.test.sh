#!/usr/bin/env bash
# Replay: on 2026-11-29 the super agent launched Gharib89/skills#1396 from the waiting
# list although GitHub listed #1394 as an open blocker of it (issue #1444). Its waiting
# row named only a same-repo overlap, and neither `reconcile` nor `launch` read GitHub's
# blocked_by edges, so the row read as ready and the launch claimed the ticket; the owner
# stopped the thread by hand. Fixed: `reconcile` keeps the row out of `ready`, and a ship
# `launch` given no --blocked-by answers `waiting` naming the blocker before it claims
# anything. The fixture is hand-built: ticket numbers 1394 and 1396 of the
# fixture repo, the fake `gh` routing 1396's blocked_by to an open 1394.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh

reset
issue 1396 "fix: the later ticket" ready-for-agent S
sa_route "repos/$repo/issues/1396/dependencies/blocked_by?per_page=100" \
  "[$(jq -cn --arg u "https://api.github.com/repos/$repo" '{number: 1394, state: "open", repository_url: $u}')]"
bash "$s/ledger.sh" --ledger "$led" wait "$repo#1396" --reason "same repo: $repo#1395 overlaps this ticket's area" >/dev/null

out=$(bash "$s/reconcile.sh" --ledger "$led"); out=${out%%$'\n'*}
check "reconcile does not list the ticket with an open GitHub blocker as ready" false \
  "$(jq --arg k "$repo#1396" '[.ready[].key] | index($k) != null' <<<"$out")"

rm -f "$SA_FAKE/calls"
out=$(L 1396 --area x); rc=$?
check "a launch with no --blocked-by answers waiting, naming the open blocker" "1 waiting [\"$repo#1394\"]" \
  "$rc $(jq -r .reason <<<"$out") $(jq -c .detail.blockers <<<"$out")"
check "and posts no claim" 0 "$(grep -c -- '-X POST' "$SA_FAKE/calls")"

finish
