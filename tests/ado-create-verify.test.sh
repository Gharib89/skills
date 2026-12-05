#!/usr/bin/env bash
# Azure DevOps comment creates are create-then-verify (#1526): one POST, and a
# failed POST is read back before it is reported, because a 5xx can be the
# response lost on the way back from a POST that landed. A found comment answers
# success and no second POST goes out; a read-back that finds none reports the
# POST's failure; a read-back that itself fails reports the failure too, never
# "not posted" and never a second POST. Covers the PR comment, the work-item
# discussion comment and the thread reply. The transport (`azw`, `invoke`,
# `invokew`) is stubbed, so no case reaches `az`.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
SHIP_ORG_URL=https://dev.azure.com/org SHIP_PROJECT=proj SHIP_REPO=repo
source skills/ship-run/scripts/_lib.sh
source skills/ship-run/scripts/host/ado.sh

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT
printf 'a comment\n' > "$work/body.md"
calls=$work/calls
reset() { : > "$calls"; READ=ok; }
posts() { grep -c '^POST' "$calls"; }
sleep() { :; }
host_identity() { echo me@x; }

# The host: a POST fails with 503 (its response lost); what the read-back sees
# is each case's input. READ=ok answers $LANDED, READ=fail fails the read.
FUTURE=2999-01-01T00:00:00Z
post_503() { echo POST >> "$calls"; echo '{"status":503}'; return 1; }
read_back() { echo GET >> "$calls"; case $READ in ok) printf '%s' "$LANDED" ;; empty) ;; *) return 1 ;; esac; }
invokew() { post_503; }
azw() { post_503; }
invoke() { read_back; }

thread() { # <content> <author> <date>
  jq -n --arg c "$1" --arg a "$2" --arg d "$3" \
    '{id: 41, publishedDate: $d, comments: [{id: 1, content: $c, publishedDate: $d, author: {uniqueName: $a}}]}'
}

posted_comment() { # <author> <date>
  jq -n --arg a "$1" --arg d "$2" '{comments: [{id: 5, text: "hi", createdDate: $d, createdBy: {uniqueName: $a}}]}'
}

# PR comment
reset; LANDED=$(jq -n --argjson t "$(thread 'a comment
' me@x $FUTURE)" '{value: [$t]}')
out=$(host_pr_comment 7 "$work/body.md"); rc=$?
check_rc "pr comment: a lost response that landed succeeds" 0 $rc
check "pr comment: answers with the found thread's id" 41 "$(jq -r .id <<<"$out")"
check "pr comment: the url names the thread" \
  "https://dev.azure.com/org/proj/_git/repo/pullrequest/7?discussionId=41" "$(jq -r .url <<<"$out")"
check "pr comment: posted once, then read back" "POST GET" "$(paste -sd' ' "$calls")"

reset; LANDED='{"value": []}'
out=$(host_pr_comment 7 "$work/body.md"); rc=$?
check_rc "pr comment: nothing found reports failure" 1 $rc
check "pr comment: with the POST's status" 503 "$(jq -r .status <<<"$out")"
check "pr comment: and no second POST" 1 "$(posts)"

reset; READ=fail
out=$(host_pr_comment 7 "$work/body.md"); rc=$?
check_rc "pr comment: a failed read-back reports failure" 1 $rc
check "pr comment: with the POST's status" 503 "$(jq -r .status <<<"$out")"
check "pr comment: marked unavailable, which a found-nothing read is not" unavailable "$(jq -r .detail <<<"$out")"
check "pr comment: and no second POST" 1 "$(posts)"

# A local clock running ahead of the host: the landed comment is stamped a few
# seconds before this call began, and still counts.
SKEWED=$(date -u -d '10 seconds ago' +%Y-%m-%dT%H:%M:%SZ) # clock-exception: the adapter reads the real clock for its read-back window
reset; LANDED=$(jq -n --argjson t "$(thread 'a comment
' me@x $SKEWED)" '{value: [$t]}')
host_pr_comment 7 "$work/body.md" >/dev/null; rc=$?
check_rc "pr comment: a landed comment stamped before the local start is found" 0 $rc
reset; LANDED=$(posted_comment me@x $SKEWED)
host_issue_comment 7 hi >/dev/null; rc=$?
check_rc "issue comment: a landed comment stamped before the local start is found" 0 $rc

# A read that exits 0 and answers nothing is no verdict either: it is not "none found".
reset; READ=empty
out=$(host_pr_comment 7 "$work/body.md"); rc=$?
check_rc "pr comment: an empty read-back reports failure" 1 $rc
check "pr comment: marked unavailable" unavailable "$(jq -r .detail <<<"$out")"

# An identical comment is not the one this call posted when it predates the
# attempt, or when someone else left it: one violation per fixture.
reset; LANDED=$(jq -n --argjson t "$(thread 'a comment
' me@x 2000-01-01T00:00:00Z)" '{value: [$t]}')
host_pr_comment 7 "$work/body.md" >/dev/null; rc=$?
check_rc "pr comment: a twin from before the attempt does not stand in for the post" 1 $rc

reset; LANDED=$(jq -n --argjson u "$(thread 'a comment
' other@x $FUTURE)" '{value: [$u]}')
host_pr_comment 7 "$work/body.md" >/dev/null; rc=$?
check_rc "pr comment: someone else's twin does not stand in for the post" 1 $rc

# Work-item comment
reset; LANDED=$(posted_comment me@x $FUTURE)
out=$(host_issue_comment 7 hi); rc=$?
check_rc "issue comment: a lost response that landed succeeds" 0 $rc
check "issue comment: prints nothing on success, as before" "" "$out"
check "issue comment: posted once, then read back" "POST GET" "$(paste -sd' ' "$calls")"

reset; LANDED='{"comments": []}'
out=$(host_issue_comment 7 hi); rc=$?
check_rc "issue comment: nothing found reports failure" 1 $rc
check "issue comment: with the POST's status" 503 "$(jq -r .status <<<"$out")"
check "issue comment: and no second POST" 1 "$(posts)"

reset; READ=fail
out=$(host_issue_comment 7 hi); rc=$?
check_rc "issue comment: a failed read-back reports failure" 1 $rc
check "issue comment: marked unavailable" unavailable "$(jq -r .detail <<<"$out")"
check "issue comment: and no second POST" 1 "$(posts)"

reset; READ=empty
out=$(host_issue_comment 7 hi); rc=$?
check_rc "issue comment: an empty read-back reports failure" 1 $rc
check "issue comment: marked unavailable" unavailable "$(jq -r .detail <<<"$out")"

reset; LANDED=$(posted_comment other@x $FUTURE)
host_issue_comment 7 hi >/dev/null; rc=$?
check_rc "issue comment: someone else's twin does not stand in for the post" 1 $rc

reset; LANDED=$(posted_comment me@x 2000-01-01T00:00:00Z)
host_issue_comment 7 hi >/dev/null; rc=$?
check_rc "issue comment: a twin from before the attempt does not stand in for the post" 1 $rc

# The host stores a body's `&`, `<`, `>`, quotes and emoji as entities (probed on the lab).
reset; LANDED=$(jq -n --arg d "$FUTURE" '{comments: [{id: 5, text: "a &amp; b &lt; c &gt; d &quot;q&quot; &#129302; ok\n<span data-ship=1></span>\n", createdDate: $d, createdBy: {uniqueName: "me@x"}}]}')
host_issue_comment 7 "$(printf 'a & b < c > d "q" \xf0\x9f\xa4\x96 ok\n<span data-ship=1></span>\n')" >/dev/null; rc=$?
check_rc "issue comment: a body the host stored as entities is found" 0 $rc

# `&amp;lt;` is the literal text `&lt;`, so a body that says `&lt;` is found, and a body
# whose stored text differs is not.
reset; LANDED=$(jq -n --arg d "$FUTURE" '{comments: [{id: 5, text: "write &amp;lt; for a less-than", createdDate: $d, createdBy: {uniqueName: "me@x"}}]}')
host_issue_comment 7 'write &lt; for a less-than' >/dev/null; rc=$?
check_rc "issue comment: a literal entity in the body decodes once" 0 $rc
host_issue_comment 7 'write < for a less-than' >/dev/null; rc=$?
check_rc "issue comment: a body the stored text does not contain is not found" 1 $rc

# Thread reply: the thread is the read-back, and the root read comes first.
_thread_raw() { echo GET >> "$calls"; case $READ in ok) printf '%s' "$LANDED" ;; empty) ;; *) return 1 ;; esac; }
reply_thread() { jq -n --arg a "$1" '{comments: [{id: 3}, {id: 4, parentCommentId: 3, content: "a comment\n", author: {uniqueName: $a}}]}'; }
reset; LANDED=$(reply_thread me@x)
out=$(host_pr_reply_thread 7 41 "$work/body.md"); rc=$?
check_rc "reply: a lost response that landed succeeds" 0 $rc
check "reply: answers replied" true "$(jq -r .replied <<<"$out")"
check "reply: posted once" 1 "$(posts)"

reset; LANDED='{"comments": [{"id": 3}]}'
out=$(host_pr_reply_thread 7 41 "$work/body.md" 2>/dev/null); rc=$?
check_rc "reply: nothing found reports failure" 1 $rc
check "reply: with the POST's status" 503 "$(jq -r .status <<<"$out")"
check "reply: and no second POST" 1 "$(posts)"

# The root read must answer for the POST to go out, so a failing or empty read-back
# is the second read: these stubs answer the first call and fail or go empty after.
reset; LANDED='{"comments": [{"id": 3}]}'
_thread_raw() { echo GET >> "$calls"; [ "$(grep -c GET "$calls")" -lt 2 ] && { printf '%s' "$LANDED"; return 0; }; return 0; }
out=$(host_pr_reply_thread 7 41 "$work/body.md" 2>/dev/null); rc=$?
check_rc "reply: an empty read-back reports failure" 1 $rc
check "reply: marked unavailable" unavailable "$(jq -r .detail <<<"$out")"
check "reply: and no second POST" 1 "$(posts)"

# The root read must succeed for the POST to go out, so the case where only the
# read-back fails is the second read: the stub fails from its second call on.
reset; LANDED='{"comments": [{"id": 3}]}'
_thread_raw() { echo GET >> "$calls"; [ "$(grep -c GET "$calls")" -lt 2 ] || return 1; printf '%s' "$LANDED"; }
out=$(host_pr_reply_thread 7 41 "$work/body.md" 2>/dev/null); rc=$?
check_rc "reply: a failed read-back reports failure" 1 $rc
check "reply: marked unavailable" unavailable "$(jq -r .detail <<<"$out")"
check "reply: with the POST's status" 503 "$(jq -r .status <<<"$out")"
check "reply: and no second POST" 1 "$(posts)"

finish
