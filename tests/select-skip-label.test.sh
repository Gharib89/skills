#!/usr/bin/env bash
# The profile's `Skip label:` line under `## Cloud lane` (#1665): in a cloud
# sandbox `select` passes over a candidate carrying that label, because the run
# could not verify its change there; anywhere else the line decides nothing.
# Driven over the Host fake, then over each adapter's own ready list.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

root=$PWD scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo; export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git

profile() { printf '## Cloud lane\n\nPR cap: 3\n%s\n' "$1" > "$repo/docs/agents/ship.md"; }
# <labels-json of 10> [<labels-json of 11>]: 10 is the older; none is blocked.
ready() {
  rm -rf "$SHIP_FAKE"; mkdir -p "$SHIP_FAKE"
  printf '[]\n' | tee "$SHIP_FAKE/host_issue_blockers_open.1.json" > "$SHIP_FAKE/host_issue_subissues_open.1.json"
  jq -cn --argjson a "$1" --argjson b "${2:-null}" '[{number: 10, labels: $a}, (if $b then {number: 11, labels: $b} else empty end)]
    | map(. + {title: "t", created_at: "2026-01-01T00:00:00Z"})' > "$SHIP_FAKE/host_issues_ready.1.json"
}
# <CLAUDE_CODE_REMOTE value>: "<selected or reason> <exit>"
sel() {
  local out rc
  out=$(cd "$repo" && CLAUDE_CODE_REMOTE=$1 bash "$scripts/select.sh" 2>/dev/null); rc=$?
  printf '%s %s\n' "$(jq -r '.selected // .reason // .error' <<<"$out")" "$rc"
}

labelled='["ready-for-agent","local-only"]' plain='["ready-for-agent"]'
profile 'Skip label: local-only'
ready "$labelled" "$plain"
check "a sandbox passes over the older labelled issue" "11 0" "$(sel true)"
check "outside a sandbox the older labelled issue is selected" "10 0" "$(sel "")"
ready "$labelled" "$labelled"
check "every ready issue labelled leaves a sandbox nothing ready" "nothing-ready 1" "$(sel true)"
ready "$labelled" "$plain"; : > "$SHIP_FAKE/host_issue_blockers_open.1.fail"
check "a failed query about the next candidate still stops" "blockers-unavailable 1" "$(sel true)"
check "and the host was asked nothing about the issue passed over" $'host_issue_blockers_open\t11' "$(grep '^host_issue_blockers_open' "$SHIP_FAKE/calls")"

ready '["ready-for-agent","not-local-only","local-only-2"]' "$plain"
check "a label that only contains the name is not skipped" "10 0" "$(sel true)"
ready '["Local-Only"]' "$plain"
check "the name matches in any casing, as GitHub compares label names" "11 0" "$(sel true)"

for line in 'Bootstrap: None.' 'Skip label: None.' 'Skip label:'; do
  profile "$line"; ready '["ready-for-agent","None."]' "$plain"
  check "'$line' skips nothing in a sandbox" "10 0" "$(sel true)"
done
rm "$repo/docs/agents/ship.md"; ready "$labelled" "$plain"
check "no profile skips nothing in a sandbox" "10 0" "$(sel true)"

profile 'Skip label: needs a laptop'
ready '["ready-for-agent","needs","laptop"]' "$plain"
check "a name with a space is one label, not its words" "10 0" "$(sel true)"
ready '["ready-for-agent","needs a laptop"]' "$plain"
check "a name with a space is skipped" "11 0" "$(sel true)"

profile 'Skip label: `local-only`'; ready "$labelled" "$plain"
check "a value in backticks names the same label" "11 0" "$(sel true)"
jq 'map(del(.labels))' "$SHIP_FAKE/host_issues_ready.1.json" > "$work/bare"; mv "$work/bare" "$SHIP_FAKE/host_issues_ready.1.json"
check "a ready list with no labels to read stops, it never reads as unlabelled" "cannot read the ready issues' labels 2" "$(sel true)"

# Each adapter's ready list carries the labels the skip reads.
github=$(
  export SHIP_OWNER=o SHIP_REPO=r
  source "$root/skills/ship-run/scripts/_lib.sh"
  source "$root/skills/ship-run/scripts/host/github.sh"
  api() { printf '[{"number":3,"title":"t","created_at":"c","labels":[{"name":"ready-for-agent"},{"name":"needs a laptop"}]}]\n' | jq -c "${!#}"; }
  host_issues_ready ready-for-agent | jq -c '.[0].labels'
)
check "GitHub: the ready list carries each issue's labels" '["ready-for-agent","needs a laptop"]' "$github"

ado=$(
  export SHIP_ORG_URL=https://dev.azure.com/org SHIP_PROJECT=proj SHIP_REPO=repo
  source "$root/skills/ship-run/scripts/_lib.sh"
  source "$root/skills/ship-run/scripts/host/ado.sh"
  azx() { printf '%s\n' "$*" > "$work/wiql"; printf '[{"id":3,"fields":{"System.Title":"t","System.CreatedDate":"c","System.Tags":"needs a laptop; ready-for-agent"}},{"id":4,"fields":{}}]\n'; }
  host_issues_ready ready-for-agent | jq -c 'map(.labels)'
)
check "Azure DevOps: the ready list carries each work item's tags" '[["needs a laptop","ready-for-agent"],[]]' "$ado"
check "and the query asks for the tags" yes "$(grep -q 'SELECT .*\[System.Tags\].* FROM' "$work/wiql" && echo yes)"

finish
