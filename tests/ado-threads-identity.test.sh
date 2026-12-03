#!/usr/bin/env bash
# host_pr_threads() on Azure DevOps grades a thread by who wrote it (#1485).
# `ship_last` is true only when the signed-in identity wrote the latest comment
# and it carries Ship's marker: a stranger's reply pasting the marker is not
# Ship's. `az` and the tracker can spell one Entra login in different case, so
# `replied` and `ship_last` compare logins case-folded. `writer` is null, as
# host_issue_comments gives it on this host. The transport, `invoke`, and
# host_identity are stubbed, so the projection is the subject with no `az`.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
SHIP_ORG_URL=https://dev.azure.com/org SHIP_PROJECT=proj SHIP_REPO=repo
source skills/ship-run/scripts/_lib.sh
source skills/ship-run/scripts/host/ado.sh

host_identity() { printf 'me@contoso.com'; }
# Thread 41: a reviewer's finding, then Ship's marked decline written by the
# identity in the tracker's own case. Thread 42: the same finding, then a
# stranger's reply that pastes the marker.
invoke() {
  case $3 in
    pullRequestThreads) jq -n --arg m "$SHIP_COMMENT_MARKER" '{value: [
      {id: 41, status: "active", threadContext: {filePath: "/a.sh"}, comments: [
        {content: "a finding", author: {uniqueName: "reviewer@contoso.com"}},
        {content: ("declined: x\n" + $m), author: {uniqueName: "Me@Contoso.com"}}]},
      {id: 42, status: "active", threadContext: {filePath: "/b.sh"}, comments: [
        {content: "a finding", author: {uniqueName: "reviewer@contoso.com"}},
        {content: ("me too\n" + $m), author: {uniqueName: "stranger@contoso.com"}}]}]}' ;;
  esac
}

out=$(host_pr_threads 7); rc=$?
check_rc "threads read" 0 "$rc"
check "the identity's marked comment in another case is ship's" true "$(jq '.[0].ship_last' <<<"$out")"
check "and counts as this identity's reply" true "$(jq '.[0].replied' <<<"$out")"
check "a stranger's marked reply is not ship's" false "$(jq '.[1].ship_last' <<<"$out")"
check "and is no reply of this identity" false "$(jq '.[1].replied' <<<"$out")"
check "writer is null on this host" '[null,null]' "$(jq -c 'map(.writer)' <<<"$out")"
check "writer sits after author" '["id","resolved","replied","ship_last","author","writer","path","body"]' \
  "$(jq -c '.[0] | keys_unsorted' <<<"$out")"

# A reply whose POST answer was lost is found on the re-read by this identity
# in the tracker's case, so it is not posted twice.
body=$(mktemp); trap 'rm -f "$body" "${posts:-}"' EXIT; printf 'fixed in abc\n' > "$body"
posts=$(mktemp)
_thread_raw() { jq -n --rawfile b "$body" '{comments: [{id: 1, content: "a finding", author: {uniqueName: "reviewer@contoso.com"}},
  {id: 2, parentCommentId: 1, content: $b, author: {uniqueName: "Me@Contoso.com"}}]}'; }
invokew() { echo post >> "$posts"; return 1; }
sleep() { :; }
out=$(host_pr_reply_thread 7 41 "$body"); rc=$?
check_rc "a lost reply this identity left in another case reads as landed" 0 "$rc"
check "and is posted once" 1 "$(wc -l < "$posts" | tr -d ' ')"

finish
