#!/usr/bin/env bash
# poll-pr --reviewer <name>: the Reviewer named by its profile block, with the
# login, the landing rule, the run to await and the default bound derived from
# that block rather than passed flag by flag (#235).
#
# Driven end to end over the Host fake inside a throwaway checkout whose origin
# names GitHub, carrying a fixture profile: the two blocks in the shape this
# repo's own profile carries them, plus an on-push block. A fixture rather than
# a copy, so a profile edit (a third reviewer, the documented ruleset flip that
# moves copilot to on-push) leaves these cases alone. The refusals are asserted
# to reach no host: no call is recorded.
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
cat > "$repo/docs/agents/ship.md" <<'EOF'
## Reviewers

### copilot

Login: copilot-pull-request-reviewer[bot]
Trigger: on-request
Request: None.
Workflow: None.
Cap: 3
Gating: no
Fallback-for: None.

### claude

Login: claude[bot]
Trigger: on-request
Request: comment @claude
Workflow: .github/workflows/claude-review.yml
Cap: 2
Gating: no
Fallback-for: copilot

### pusher

Login: pusher[bot]
Trigger: on-push
Request: None.
Workflow: None.
Cap: None.
Gating: no
Fallback-for: None.

## Coding standards
EOF

since=2026-09-17T11:58:00Z
round() { # <login>
  jq -cn --arg l "$1" '{id: "1", login: $l, state: "comment", substantive: true,
    submitted_at: "2026-09-17T12:00:00Z", body: "- a finding"}'
}
reset() { # <login>: one round by that login, landed after $since
  rm -f "$SHIP_FAKE"/*
  jq -cn --argjson r "$(round "$1")" '{on_head: [], all: [$r], total: 1}' \
    > "$SHIP_FAKE/host_pr_reviews.1.json"
  echo null > "$SHIP_FAKE/host_pr_reviewer_blocked.1.json"
}
poll() { ( cd "$repo" && bash "$mech" 7 --interval 1 "$@" ); }
called() { cut -f1 "$SHIP_FAKE/calls" 2>/dev/null | sort -u | tr '\n' ' ' | sed 's/ $//'; }

reset 'copilot-pull-request-reviewer[bot]'
out=$(poll --reviewer copilot --since "$since"); rc=$?
check_rc "copilot's round lands" 0 "$rc"
check "copilot awaits its login under the since rule, no run, the 600 s bound" \
  '{"name":"copilot","login":"copilot-pull-request-reviewer[bot]","rule":"since","await_run":null,"timeout":600}' \
  "$(jq -c .reviewer <<<"$out")"
check "and it lands by time" since "$(jq -r .landed_by <<<"$out")"
check "no workflow run is read for the host's request call" '' \
  "$(grep '^host_workflow_runs' "$SHIP_FAKE/calls")"

reset 'claude[bot]'
out=$(poll --reviewer claude --since "$since"); rc=$?
check_rc "claude's round lands" 0 "$rc"
check "claude awaits its login under the since rule, its workflow run, the 60 s bound" \
  '{"name":"claude","login":"claude[bot]","rule":"since","await_run":".github/workflows/claude-review.yml","timeout":60}' \
  "$(jq -c .reviewer <<<"$out")"
check "the run read names the block's Workflow: and the --since" \
  "host_workflow_runs	.github/workflows/claude-review.yml	$since" \
  "$(grep '^host_workflow_runs' "$SHIP_FAKE/calls" | sort -u)"
check "and the reviewer rides the brief too" claude \
  "$(poll --reviewer claude --since "$since" --brief | jq -r .reviewer.name)"

reset 'claude[bot]'
out=$(poll --reviewer claude --since "$since" --timeout 5)
check "a --timeout given wins over the derived bound" 5 "$(jq -r .reviewer.timeout <<<"$out")"

# A landed round beside exit 1: the brief names why the window did not finish
# (#667), since it carries neither `checks` nor the host head's staleness.
cause() { jq -c '{done, pending_checks, stale, not_reviewed}' <<<"$1"; }
reset 'claude[bot]'
out=$(poll --reviewer claude --since "$since" --brief); rc=$?
check_rc "a landed round on the current head with every check done is exit 0" 0 "$rc"
check "and the brief says done, no check pending, the head current" \
  '{"done":true,"pending_checks":[],"stale":false,"not_reviewed":null}' "$(cause "$out")"

reset 'claude[bot]'
echo '[{"name":"lint","status":"pending"},{"name":"fake-leg","status":"success"}]' \
  > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(poll --reviewer claude --since "$since" --brief --timeout 2); rc=$?
check_rc "a landed round with a check still pending at --timeout is exit 1" 1 "$rc"
check "and the brief names the pending check, the head current" \
  '{"done":false,"pending_checks":["lint"],"stale":false,"not_reviewed":null}' "$(cause "$out")"

# --ci-pending-ok, phase 7's flag: a landed round ends the poll whatever the
# checks say (#1655). Two pending passes, then green: the flag reads the settled
# round once, and the same fixture without it reads it on every pass.
n() { cat "$SHIP_FAKE/$1.n" 2>/dev/null || echo 0; }
ci_settles_on_pass_3() {
  echo '[{"name":"lint","status":"pending"}]' > "$SHIP_FAKE/host_pr_checks.1.json"
  echo '[{"name":"lint","status":"success"}]' > "$SHIP_FAKE/host_pr_checks.3.json"
}
reset 'claude[bot]'; ci_settles_on_pass_3
out=$(poll --reviewer claude --since "$since" --brief --ci-pending-ok); rc=$?
check_rc "--ci-pending-ok: a landed round beside a pending check is exit 0" 0 "$rc"
check "and the brief still names the pending check, the head and the run" \
  '{"done":true,"pending_checks":["lint"],"stale":false,"not_reviewed":null} completed' \
  "$(cause "$out") $(jq -r .reviewer_run.status <<<"$out")"
check "the settled round is read once" 1 "$(n host_pr_reviews)"
[ -z "${SHOW_CALLS:-}" ] || printf 'with the flag: %s adapter calls\n' "$(wc -l < "$SHIP_FAKE/calls")"
reset 'claude[bot]'; ci_settles_on_pass_3
out=$(poll --reviewer claude --since "$since" --brief); rc=$?
check "without it the poll waits the checks out" '0 [] 3' \
  "$rc $(jq -c .pending_checks <<<"$out") $(n host_pr_reviews)"
[ -z "${SHOW_CALLS:-}" ] || printf 'without it: %s adapter calls\n' "$(wc -l < "$SHIP_FAKE/calls")"

# The flag drops the wait on checks and nothing else.
lint_pending() { echo '[{"name":"lint","status":"pending"}]' > "$SHIP_FAKE/host_pr_checks.1.json"; }
reset 'claude[bot]'; lint_pending
out=$(poll --reviewer claude --since "$since" --brief --ci-pending-ok --timeout 2 --sha 0ther); rc=$?
check "--ci-pending-ok on a stale head still waits, then is not done" \
  '1 {"done":false,"pending_checks":["lint"],"stale":true,"not_reviewed":null}' "$rc $(cause "$out")"

reset 'claude[bot]'; lint_pending
run() { jq -cn --arg s "$1" --argjson c "$2" '[{status: $s, conclusion: $c, created_at: "2026-09-17T11:59:00Z",
  url: "https://example.invalid/runs/10", title: "t"}]'; }
jq -cn '{number: 7, url: "u", title: "t", body: "", head_sha: "deadbee", head_ref: "fix/x-7",
  base_ref: "main", state: "open", mergeable: "clean"}' > "$SHIP_FAKE/host_pr_get.1.json"
run in_progress null > "$SHIP_FAKE/host_workflow_runs.1.json"
run completed '"success"' > "$SHIP_FAKE/host_workflow_runs.2.json"
echo '{"denied":3}' > "$SHIP_FAKE/host_run_denials.1.json"
# The ceiling counts from the request, so this one is recent.
recent=$(jq -nr 'now - 60 | floor | todateiso8601')
jq -cn --arg t "$(jq -nr 'now | floor | todateiso8601')" '{on_head: [], total: 1, all: [{id: "1", login: "claude[bot]",
  state: "comment", substantive: true, submitted_at: $t, body: "- a finding"}]}' > "$SHIP_FAKE/host_pr_reviews.1.json"
out=$(poll --reviewer claude --since "$recent" --brief --ci-pending-ok); rc=$?
check "--ci-pending-ok still waits out the round's own run, for its denial count" '0 completed 3 2' \
  "$rc $(jq -r '"\(.reviewer_run.status) \(.reviewer_run.denied)"' <<<"$out") $(n host_pr_reviews)"

reset 'claude[bot]'; lint_pending
echo '{"on_head":[],"all":[],"total":0}' > "$SHIP_FAKE/host_pr_reviews.1.json"
out=$(poll --reviewer claude --since "$since" --brief --ci-pending-ok --timeout 2); rc=$?
check "--ci-pending-ok with no round waits the window out" '1 null' "$rc $(jq -c .landed_by <<<"$out")"

reset 'claude[bot]'; lint_pending
echo '{"on_head":[],"all":[],"total":0}' > "$SHIP_FAKE/host_pr_reviews.1.json"
jq -cn --argjson r "$(round 'claude[bot]')" '{on_head: [], all: [$r], total: 1}' > "$SHIP_FAKE/host_pr_reviews.4.json"
cur=$(SHIP_CALL_CAP=1 poll --reviewer claude --since "$since" --brief --ci-pending-ok | jq -r .cursor)
out=$(poll --reviewer claude --brief --ci-pending-ok --cursor "$cur"); rc=$?
check "--ci-pending-ok lands across a cursor" '0 since ["lint"]' \
  "$rc $(jq -r '"\(.landed_by) \(.pending_checks | tojson)"' <<<"$out")"

reset 'claude[bot]'
out=$(poll --reviewer claude --since "$since" --brief --timeout 2 --sha 0ther); rc=$?
check_rc "a since-landed round with the host on another head is exit 1" 1 "$rc"
check "and the brief says the head is stale, no check pending, the verdict kept" \
  '{"done":false,"pending_checks":[],"stale":true,"not_reviewed":null}' "$(cause "$out")"

reset 'pusher[bot]'
jq -cn --argjson r "$(round 'pusher[bot]')" '{on_head: [$r], all: [$r], total: 1}' \
  > "$SHIP_FAKE/host_pr_reviews.1.json"
out=$(poll --reviewer pusher); rc=$?
check_rc "an on-push reviewer polls without --since" 0 "$rc"
check "and lands under the head rule, on the 480 s bound" 'head head 480' \
  "$(jq -r '[.reviewer.rule, .landed_by, .reviewer.timeout] | join(" ")' <<<"$out")"

# Refusals: each is exit 2 and each is answered before the host is loaded.
refuse() { # <case> <expected-error> <flags...>
  local c=$1 e=$2 o r; shift 2
  rm -f "$SHIP_FAKE"/*
  o=$(poll "$@" 2>/dev/null); r=$?
  check_rc "$c is tooling" 2 "$r"
  check "$c" "$e" "$(jq -r .error <<<"$o")"
  check "$c reaches no host" '' "$(called)"
}
refuse "a name no block carries lists the names the profile carries" \
  'no ## Reviewers block is named nobody; the profile names: copilot, claude, pusher' \
  --reviewer nobody --since "$since"
refuse "--ci-pending-ok with no reviewer has no round to end on" \
  '--ci-pending-ok needs --reviewer' --ci-pending-ok
refuse "--since with an on-push reviewer is refused" \
  'pusher is on-push, whose rounds land on the head: --since does not apply' \
  --reviewer pusher --since "$since"
# Without --since the poll asks the host for the request instant, and only a host
# with none refuses: the one refusal that does reach a host, with that one read.
rm -f "$SHIP_FAKE"/*
out=$(poll --reviewer copilot 2>/dev/null); rc=$?
check_rc "copilot without --since, and a host with no request instant, is tooling" 2 "$rc"
check "and it is refused with the rule's own line" \
  'copilot is on-request, whose rounds land by time: --since <iso> is required' "$(jq -r .error <<<"$out")"
check "and only the request-instant read reached the host" host_pr_requested_at "$(called)"

rm "$repo/docs/agents/ship.md"
refuse "a checkout with no profile is refused" \
  "no ship profile at $(cd "$repo" && git rev-parse --show-toplevel)/docs/agents/ship.md; --reviewer reads it" \
  --reviewer copilot --since "$since"

finish
