#!/usr/bin/env bash
# `run-file tasks` answers the profile's self-review cap and subagent limit, the
# two counts a run needs again after a compaction (#1659), so it re-reads them
# without a second preflight. Driven over the Host fake beside `preflight none`,
# the call it stands in for: the same values from the same profile, with no host
# call. The placement and value cases of the two lines live in
# preflight-self-review-cap.test.sh and preflight-subagent-limit.test.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d) || exit 2; trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git

printf 'me\n'   > "$SHIP_FAKE/host_identity.1.json"
printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"
printf 'copilot-pull-request-reviewer[bot]\n' > "$SHIP_FAKE/host_copilot_login.1.json"

profile() { printf '## Reviewers\n\n%s\n\n## Coding standards\n\ndocs/x.md\n' "$1" > "$repo/docs/agents/ship.md"; }
calls() { rm -f "$SHIP_FAKE/calls" "$SHIP_FAKE"/*.n; }
count() { cat "$SHIP_FAKE/calls" 2>/dev/null | wc -l | tr -d ' '; }
limits() { jq -c '[.self_review_cap, .subagent_limit]'; }
preflight() { ( cd "$repo" && bash "$scripts/preflight.sh" none 2>/dev/null ); }
tasks() { ( cd "$repo" && bash "$scripts/run-file.sh" tasks --file "$rf" 2>/dev/null ); }

rf=$( cd "$repo" && bash "$scripts/run-file.sh" init 1 --scratchpad "$work" 2>/dev/null | jq -r .run_file )

profile $'Self-review cap: 2\nSubagent limit: 45\n\n### copilot\n\nLogin: x\nTrigger: auto-once'
calls; out=$(tasks); rc=$?
check_rc "tasks answers" 0 "$rc"
check "tasks reads the cap and the limit" '[2,45]' "$(limits <<<"$out")"
check "with no host call" 0 "$(count)"
check "beside the ten tasks" 10 "$(jq '.tasks | length' <<<"$out")"
calls; out=$(preflight)
check "preflight reads the same two" '[2,45]' "$(limits <<<"$out")"
check "at the cost of host calls" true "$([ "$(count)" -gt 0 ] && echo true)"

for case in 'None.|[3,30]' 'Self-review cap: x|[null,30]' 'Subagent limit: 120|[3,null]'; do
  profile "${case%%|*}"
  check "tasks on '${case%%|*}'" "${case#*|}" "$(tasks | limits)"
  check "preflight on '${case%%|*}'" "${case#*|}" "$(preflight | limits)"
done

# A profile that cannot be read is no count, never the default. Root reads it anyway.
if [ "$(id -u)" -ne 0 ]; then
  profile 'Self-review cap: 1'; chmod 000 "$repo/docs/agents/ship.md"
  check "an unreadable profile: no cap and no limit" '[null,null]' "$(tasks | limits)"
  check "preflight refuses it by name" "profile invalid: Self-review cap: the profile cannot be read" \
    "$(preflight | jq -r '.reasons[] | select(startswith("profile invalid: Self-review cap"))')"
else echo "skipped under root: the unreadable profile"; fi

rm -f "$repo/docs/agents/ship.md"
out=$(tasks); rc=$?
check_rc "no profile: tasks still answers" 0 "$rc"
check "no profile: no cap and no limit, as preflight answers" '[null,null]' "$(limits <<<"$out")"
check "preflight with no profile" '[null,null]' "$(preflight | limits)"

finish
