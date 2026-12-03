#!/usr/bin/env bash
# The commit a review round names (#1487): `commit_id` on a review row, kept by
# poll-pr's full shape and by `--brief`'s `rounds[]`, null where the host names
# none. The `tree unchanged` stop takes its stamp from it: the commit the round
# reviewed, not the head the request went to.
#
# Driven end to end over the Host fake inside a throwaway checkout whose origin
# names GitHub, on the `plain` block (the since rule lands a round on any head).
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
sha_a=aaaaaaa1111111111111111111111111111111aa
sha_b=bbbbbbb2222222222222222222222222222222bb

rm -f "${SHIP_FAKE:?}"/*
jq -cn --arg b "$sha_b" '{number: 7, url: "https://example.invalid/7", title: "t", body: "",
  head_sha: $b, head_ref: "fix/x-7", base_ref: "main", state: "open", mergeable: "clean"}' \
  > "$SHIP_FAKE/host_pr_get.1.json"
echo null > "$SHIP_FAKE/host_pr_reviewer_blocked.1.json"
echo '[]' > "$SHIP_FAKE/host_pr_checks.1.json"
echo '"someone"' > "$SHIP_FAKE/host_identity.1.json"
# Round 1 reviewed A while the request went to B; round 2 names no commit.
jq -cn --arg a "$sha_a" '{on_head: [], total: 2, all: [
  {id: "1", login: "claude[bot]", state: "comment", commit_id: $a, submitted_at: "2026-09-17T12:00:00Z", body: "- finding one"},
  {id: "2", login: "claude[bot]", state: "comment", commit_id: null, submitted_at: "2026-09-17T12:05:00Z", body: "- finding two"}]}' \
  > "$SHIP_FAKE/host_pr_reviews.1.json"

poll() { ( cd "$repo" && bash "$mech" 7 --reviewer plain --interval 1 --since "$since" "$@" ); }

out=$(poll --brief)
check "--brief keeps the commit a round reviewed" "$sha_a" "$(jq -r '.rounds[] | select(.id == "1") | .commit_id' <<<"$out")"
check "--brief says null where the host named none" null "$(jq -c '.rounds[] | select(.id == "2") | .commit_id' <<<"$out")"
check "every brief round row has the key" true "$(jq '[.rounds[] | has("commit_id")] | all' <<<"$out")"

out=$(poll)
check "the full shape keeps it on reviews.all" "$sha_a" "$(jq -r '.reviews.all[] | select(.id == "1") | .commit_id' <<<"$out")"
check "and null on a row naming none" null "$(jq -c '.reviews.all[] | select(.id == "2") | .commit_id' <<<"$out")"

# The GitHub adapter's own projection of raw review objects: the review's
# `commit_id`, null where the object has none.
SHIP_OWNER=o SHIP_REPO=r
source skills/ship-run/scripts/_lib.sh
source skills/ship-run/scripts/host/github.sh
proj=$(jq -cn --arg a "$sha_a" '[{id: 1, user: {login: "claude[bot]"}, state: "COMMENTED", body: "x",
    submitted_at: "2026-09-17T12:00:00Z", commit_id: $a},
  {id: 2, user: {login: "claude[bot]"}, state: "COMMENTED", body: "y", submitted_at: "2026-09-17T12:05:00Z"}] | .[]' \
  | jq -s --arg sha "$sha_b" --argjson full '[]' "$_gh_reviews_projection")
check "the GitHub projection keeps the review's commit_id" "$sha_a" "$(jq -r '.all[] | select(.id == "1") | .commit_id' <<<"$proj")"
check "and null where the review has none" null "$(jq -c '.all[] | select(.id == "2") | .commit_id' <<<"$proj")"

finish
