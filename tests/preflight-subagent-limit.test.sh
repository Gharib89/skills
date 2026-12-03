#!/usr/bin/env bash
# preflight's subagent_limit (#1458): the minutes a subagent call may run before
# the run stops it and dispatches it once more, from the profile's optional
# `Subagent limit:` line (column 0, under `## Reviewers` above its first `###`
# block, outside a fence), 30 when the line is absent, and a `profile invalid:`
# reason with a null limit when its value is not a whole number from 1 to 119,
# since the background Bash call that times it runs 120 minutes at most.
# The line is read the way `Self-review cap:` is, so this file covers the
# value and the neighbouring label; the placement cases live in
# preflight-self-review-cap.test.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
export GIT_ALLOW_PROTOCOL=file
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
printf 'me\n'   > "$SHIP_FAKE/host_identity.1.json"
printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"
printf 'copilot-pull-request-reviewer[bot]\n' > "$SHIP_FAKE/host_copilot_login.1.json"

profile() { printf '## Reviewers\n\n%s\n\n## Coding standards\n\ndocs/x.md\n' "$1" > "$repo/docs/agents/ship.md"; }
preflight() { ( cd "$repo" && bash "$scripts/preflight.sh" none 2>/dev/null ); }
limit() { jq -c .subagent_limit <<<"$out"; }
reason() { jq -r '[.reasons[] | select(startswith("profile invalid: Subagent limit"))] | join("; ")' <<<"$out"; }

profile 'None.'; out=$(preflight)
check "no line: the limit is 30 minutes" 30 "$(limit)"
check "no line: no reason" "" "$(reason)"

profile $'Self-review cap: 2\nSubagent limit: 45\n\n### copilot\n\nLogin: x\nTrigger: auto-once'; out=$(preflight)
check "the line beside Self-review cap is read" 45 "$(limit)"
check "and the cap beside it still is" 2 "$(jq -c .self_review_cap <<<"$out")"

profile 'Subagent limit: 1'; out=$(preflight)
check "the smallest limit, 1, is read" 1 "$(limit)"

profile 'Subagent limit: 119'; out=$(preflight)
check "the largest limit, 119, is read" 119 "$(limit)"

for v in thirty 0 '1.5' '' '30 minutes' 120 999999999999999999999; do
  profile "Subagent limit: $v"; out=$(preflight)
  check "'$v' is refused" "profile invalid: Subagent limit: $v is not a whole number of minutes, 1 or more and at most 119" "$(reason)"
  check "'$v' leaves the limit null" null "$(limit)"
done

profile 'Subagent limit: 999999999999999999999'
check "a value too long for shell arithmetic is refused without a shell error" '' "$( ( cd "$repo" && bash "$scripts/preflight.sh" none 2>&1 >/dev/null ) | grep -i 'integer' )"

profile $'```\nSubagent limit: x\n```\n\nNone.'; out=$(preflight)
check "a fenced line is an example" 30 "$(limit)"
profile $'### copilot\n\nLogin: x\nTrigger: auto-once\nSubagent limit: 7'; out=$(preflight)
check "a line inside a reviewer block is not the line" 30 "$(limit)"

rm -f "$repo/docs/agents/ship.md"; out=$(preflight)
check "no profile: no limit" null "$(limit)"

finish
