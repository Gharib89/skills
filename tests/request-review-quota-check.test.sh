#!/usr/bin/env bash
# A reviewer block's `Quota-check:` (#1392): request-review runs the command
# once before any post, with the PR number as its last argument. Exit 0 requests
# as before, exit 1 posts nothing and reports `not_reviewed: "quota"` (exit 3),
# any other exit (a missing command 127, a missing reading 2)
# fails open and requests anyway, with the failure on the printed `check`. A
# block with no check prints today's JSON, with no `check` key.
#
# Driven over the Host fake in a throwaway GitHub-origin checkout, like
# tests/request-review.test.sh; the check commands are scripts under $work.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
T=$'\t'

mech=$PWD/skills/ship-run/scripts/request-review.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git

# profile <quota-check value>: a comment-transport block and a request-call block, both carrying the check
profile() {
  cat > "$repo/docs/agents/ship.md" <<EOF
## Reviewers

### codex

Login: chatgpt-codex-connector[bot]
Trigger: on-request
Request: comment @codex review
Workflow: native codex
Cap: 2
Gating: no
Fallback-for: None.
Quota-check: $1

### copilot

Login: copilot-pull-request-reviewer[bot]
Trigger: on-request
Request: None.
Workflow: None.
Cap: 3
Gating: no
Fallback-for: None.
Quota-check: $1

## Coding standards
EOF
}
cat > "$work/adapter.sh" <<ADAPTER
source "$PWD/tests/host-fake.sh" || return 1
host_pr_comment() { cp "\$2" "\$SHIP_FAKE/posted"; _host_fake host_pr_comment "\$@"; }
ADAPTER
export SHIP_HOST_ADAPTER=$work/adapter.sh

# A check that records its arguments and the directory it ran in, prints a reason, and exits $1.
mkcheck() { # <exit> <printed line>
  printf '#!/usr/bin/env bash\nprintf "%%s|%%s\\n" "$PWD" "$*" >> "%s/check-calls"\nprintf "%s\\n"\nexit %s\n' "$work" "$2" "$1" > "$work/check.sh"
  chmod +x "$work/check.sh"
}
run()   { ( cd "$repo" && bash "$mech" "$@" ); }
reset() { rm -f "$SHIP_FAKE"/* "$work/check-calls"; }
comment_answer() { printf '%s\n' '{"id": 5, "url": "https://example.invalid/pull/7#issuecomment-5", "created_at": "2026-09-17T12:01:02Z"}' > "$SHIP_FAKE/host_pr_comment.1.json"; }
request_answer() { printf '%s\n' '{"requested": true, "readback": ["copilot-pull-request-reviewer[bot]"], "requested_at": "2026-09-17T12:03:04Z"}' > "$SHIP_FAKE/host_pr_request_review.1.json"; }

profile "$work/check.sh"

reset; mkcheck 0 "ahead of pace" ; comment_answer
out=$(run 7 --reviewer codex); rc=$?
check_rc "a passing check requests: exit 0" 0 "$rc"
check "the comment is posted" 'host_pr_comment' "$(cut -f1 "$SHIP_FAKE/calls" | tr '\n' ' ' | sed 's/ $//')"
check "the check ran once, in the checkout, with the PR number last" "$(cd "$repo" && pwd -P)|7" "$(cat "$work/check-calls")"
check "a passing check adds its reading to the JSON" \
  '{"pr":7,"name":"codex","login":"chatgpt-codex-connector[bot]","requested":true,"readback":["https://example.invalid/pull/7#issuecomment-5"],"requested_at":"2026-09-17T12:01:02Z","check":{"exit":0,"line":"ahead of pace"}}' \
  "$(jq -c . <<<"$out")"

reset; mkcheck 1 "5 hour bucket under its floor, resets 9pm"
out=$(run 7 --reviewer codex); rc=$?
check_rc "a declining check exits 3" 3 "$rc"
check "and posts nothing" '' "$(cat "$SHIP_FAKE/calls" 2>/dev/null)"
check "the JSON names the quota cause and the check's line" \
  '{"pr":7,"name":"codex","login":"chatgpt-codex-connector[bot]","requested":false,"readback":[],"requested_at":null,"not_reviewed":"quota","check":{"exit":1,"line":"5 hour bucket under its floor, resets 9pm"}}' \
  "$(jq -c . <<<"$out")"

reset; mkcheck 1 "behind pace"
out=$(run 7 --reviewer copilot); rc=$?
check_rc "a declining check withholds the host request call too" 3 "$rc"
check "with no call at all" '' "$(cat "$SHIP_FAKE/calls" 2>/dev/null)"

reset; request_answer; mkcheck 0 ""
out=$(run 7 --reviewer copilot); rc=$?
check_rc "a passing check before the host request call exits 0" 0 "$rc"
check "the request call is made once" "host_pr_request_review${T}7${T}copilot-pull-request-reviewer[bot]" "$(cat "$SHIP_FAKE/calls")"
check "an empty reading is a null line" '{"exit":0,"line":null}' "$(jq -c .check <<<"$out")"

reset; comment_answer; mkcheck 2 "no saved read"
out=$(run 7 --reviewer codex); rc=$?
check_rc "a check that exits 2 fails open: the request goes out" 0 "$rc"
check "the failure is on the JSON" '{"exit":2,"line":"no saved read","failed_open":true}' "$(jq -c .check <<<"$out")"
check "and requested is true" 'true' "$(jq -r .requested <<<"$out")"

reset; comment_answer
profile "$work/does-not-exist.sh"
out=$(run 7 --reviewer codex); rc=$?
check_rc "a check command that is missing fails open: exit 0" 0 "$rc"
check "the failure is exit 127 with no line" '{"exit":127,"line":null,"failed_open":true}' "$(jq -c .check <<<"$out")"
check "and the comment posted" 'host_pr_comment' "$(cut -f1 "$SHIP_FAKE/calls" | tr '\n' ' ' | sed 's/ $//')"

reset; comment_answer
profile 'None.'
out=$(run 7 --reviewer codex); rc=$?
check_rc "Quota-check: None. requests" 0 "$rc"
check "and adds no check key" 'null' "$(jq -c '.check' <<<"$out")"

reset; comment_answer
printf '#!/usr/bin/env bash\nsleep 30\n' > "$work/slow.sh"; chmod +x "$work/slow.sh"
profile "$work/slow.sh"
out=$(SHIP_QUOTA_CHECK_SECONDS=1 run 7 --reviewer codex); rc=$?
check_rc "a check that hangs past its limit fails open: exit 0" 0 "$rc"
check "killed: exit 143, failed open" '143 true' "$(jq -r '"\(.check.exit) \(.check.failed_open)"' <<<"$out")"
check "and the comment posted" 'host_pr_comment' "$(cut -f1 "$SHIP_FAKE/calls" | tr '\n' ' ' | sed 's/ $//')"

# The watchdog's sleep ends with the check (#1487): a check that returns at once
# leaves no `sleep` of the request behind. 173 is a limit nothing else uses.
reset; comment_answer; mkcheck 0 "ahead of pace"
profile "$work/check.sh"
SHIP_QUOTA_CHECK_SECONDS=173 run 7 --reviewer codex >/dev/null
left=$(pgrep -f 'sleep 173' | tr '\n' ' ')
check "no watchdog sleep outlives the request" '' "$left"
# shellcheck disable=SC2086 # the pids, split
[ -z "$left" ] || kill $left 2>/dev/null

finish
