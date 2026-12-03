#!/usr/bin/env bash
# host_pr_reviews() on Azure DevOps sends no `substantive` (#270): poll-pr grades
# every row itself (`SHIP_SUBSTANTIVE`, #268), and the host contract lists no such
# field, so a key the adapter set would contradict it. The adapter is sourced and
# its transport functions, `invoke` and `azx`, are redefined as shell functions
# answering fixtures, so the projection is the subject with no `az` behind it.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
# The adapter reads these at source time; `azx` and `invoke` are stubbed below,
# so no case here reaches a host.
SHIP_ORG_URL=https://dev.azure.com/org SHIP_PROJECT=proj SHIP_REPO=repo
source skills/ship-run/scripts/_lib.sh
source skills/ship-run/scripts/host/ado.sh

# One vote and one thread on the latest iteration: a row of each kind the
# adapter emits, in both `on_head` and `all`.
azx() { echo '[{"uniqueName": "voter@example.com", "vote": 10}]'; }
invoke() {
  case $3 in
    pullRequestIterations) echo '{"value": [{"id": 2, "createdDate": "2026-09-24T09:00:00Z"}]}' ;;
    pullRequestThreads) echo '{"value": [{"id": 41, "publishedDate": "2026-09-24T09:05:00.000Z",
      "pullRequestThreadContext": {"iterationContext": {"secondComparingIteration": 2}},
      "comments": [{"content": "a finding", "author": {"uniqueName": "reviewer@example.com"}}]},
      {"id": 42, "publishedDate": "2026-09-24T08:05:00.000Z",
      "pullRequestThreadContext": {"iterationContext": {"secondComparingIteration": 1}},
      "comments": [{"content": "an older finding", "author": {"uniqueName": "reviewer@example.com"}}]}]}' ;;
  esac
}

out=$(host_pr_reviews 7 abc123)
check "both row kinds reach on_head" "approved comment" "$(jq -r '[.on_head[].state] | join(" ")' <<<"$out")"
check "no row carries substantive" false "$(jq '[.on_head[], .all[]] | any(has("substantive"))' <<<"$out")"

# The commit a round reviewed (#1487): a thread on the latest iteration is on the
# head sha the caller passed, a thread on an older iteration and a vote name none.
check "a latest-iteration thread carries the head sha" abc123 "$(jq -r '.all[] | select(.id == "41") | .commit_id' <<<"$out")"
check "an older-iteration thread carries null" null "$(jq -c '.all[] | select(.id == "42") | .commit_id' <<<"$out")"
check "a vote carries null" null "$(jq -c '.all[] | select(.state == "approved") | .commit_id' <<<"$out")"
check "every row has the key" true "$(jq '[.on_head[], .all[]] | all(has("commit_id"))' <<<"$out")"

# A PR-level thread has no iteration context: the lab PR's reviewer rounds came
# as one. Published at or after the latest iteration it is on head, so it names
# the head sha; published before, it names none.
invoke() {
  case $3 in
    pullRequestIterations) echo '{"value": [{"id": 2, "createdDate": "2026-09-24T09:00:00Z"}]}' ;;
    pullRequestThreads) echo '{"value": [{"id": 51, "publishedDate": "2026-09-24T09:05:00.000Z",
      "comments": [{"content": "a PR-level finding", "author": {"uniqueName": "reviewer@example.com"}}]},
      {"id": 52, "publishedDate": "2026-09-24T08:05:00.000Z",
      "comments": [{"content": "an older PR-level finding", "author": {"uniqueName": "other@example.com"}}]}]}' ;;
  esac
}
out=$(host_pr_reviews 7 abc123)
check "a PR-level thread after the latest iteration carries the head sha" abc123 "$(jq -r '.all[] | select(.id == "51") | .commit_id' <<<"$out")"
check "a PR-level thread before it carries null" null "$(jq -c '.all[] | select(.id == "52") | .commit_id' <<<"$out")"
check "each on_head thread names the head" abc123 "$(jq -r '[.on_head[] | select(.id != null) | .commit_id] | unique | join(" ")' <<<"$out")"

# The iteration read fails: no thread is known to be on head, so none names the
# head sha, and an older PR-level thread is not stamped with it.
invoke() {
  case $3 in
    pullRequestIterations) return 1 ;;
    pullRequestThreads) echo '{"value": [{"id": 52, "publishedDate": "2026-09-24T08:05:00.000Z",
      "comments": [{"content": "an older PR-level finding", "author": {"uniqueName": "other@example.com"}}]}]}' ;;
  esac
}
out=$(host_pr_reviews 7 abc123)
check "a failed iteration read leaves a PR-level thread's commit_id null" null "$(jq -c '.all[] | select(.id == "52") | .commit_id' <<<"$out")"
check "and puts no thread on head" 0 "$(jq '[.on_head[] | select(.id != null)] | length' <<<"$out")"

finish
