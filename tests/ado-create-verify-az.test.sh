#!/usr/bin/env bash
# The Azure DevOps comment creates against a fake `az` (#1526): the real adapter
# runs, so each create's POST and its read-back go out as the `az devops invoke`
# and `az boards` arguments the host would receive. The fake fails every write
# the way a lost response does (HTTP 503 in its --debug log) and answers each
# read with the comment the write left, so a wrong route or resource name on a
# read-back reads as "not found" and goes red. tests/ado-create-verify.test.sh
# holds the states the fake cannot produce.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT
export ARGV_LOG=$work/argv READ_DIR=$work
cat > "$work/az" <<'FAKE'
#!/usr/bin/env bash
# One line per call: the resource of an invoke, or the verb of a boards update.
case "$1 $2" in
  "account show") echo me@x; exit 0 ;;
  "boards work-item") echo "WRITE workitem" >> "$ARGV_LOG"; w=1 ;;
  "devops invoke")
    for ((i = 1; i <= $#; i++)); do
      case ${!i} in
        --http-method) j=$((i + 1)); m=${!j} ;;
        --resource) j=$((i + 1)); r=${!j} ;;
        threadId=*) one=1 ;;
      esac
    done
    if [ "$m" = GET ]; then
      echo "READ $r${one:+ one}" >> "$ARGV_LOG"
      cat "$READ_DIR/$r${one:+.one}.json"
      exit 0
    fi
    echo "WRITE $r" >> "$ARGV_LOG"; w=1 ;;
esac
[ -n "${w:-}" ] || exit 1
printf 'DEBUG: urllib3.connectionpool: https://dev.azure.com:443 "POST /x HTTP/1.1" 503 42\n' >&2
echo 'ERROR: lost' >&2
exit 1
FAKE
chmod +x "$work/az"
PATH=$work:$PATH

SHIP_ORG_URL=https://dev.azure.com/org SHIP_PROJECT=proj SHIP_REPO=repo
source skills/ship-run/scripts/_lib.sh
source skills/ship-run/scripts/host/ado.sh
sleep() { :; }

printf 'a comment\n' > "$work/body.md"
now=$(date -u +%Y-%m-%dT%H:%M:%SZ) # clock-exception: the adapter reads the real clock for its read-back window
writes() { grep -c '^WRITE' "$ARGV_LOG"; }
reads()  { grep '^READ' "$ARGV_LOG" | paste -sd, -; }

: > "$ARGV_LOG"
jq -n --rawfile b "$work/body.md" --arg d "$now" \
  '{value: [{id: 41, comments: [{id: 1, content: $b, publishedDate: $d, author: {uniqueName: "me@x"}}]}]}' > "$work/pullRequestThreads.json"
out=$(host_pr_comment 7 "$work/body.md"); rc=$?
check_rc "pr comment: a 5xx that landed succeeds" 0 $rc
check "pr comment: answers the thread's id" 41 "$(jq -r .id <<<"$out")"
check "pr comment: one write" 1 "$(writes)"
check "pr comment: read back from the PR's threads" "READ pullRequestThreads" "$(reads)"

: > "$ARGV_LOG"
jq -n --arg d "$now" '{comments: [{id: 5, text: "<div>hi</div>", createdDate: $d, createdBy: {uniqueName: "me@x"}}]}' > "$work/comments.json"
out=$(host_issue_comment 7 hi); rc=$?
check_rc "issue comment: a 5xx that landed succeeds" 0 $rc
check "issue comment: one write" 1 "$(writes)"
check "issue comment: read back from the work item's comments" "READ comments" "$(reads)"

: > "$ARGV_LOG"
jq -n --rawfile b "$work/body.md" \
  '{comments: [{id: 3}, {id: 4, parentCommentId: 3, content: $b, author: {uniqueName: "me@x"}}]}' > "$work/pullRequestThreads.one.json"
out=$(host_pr_reply_thread 7 41 "$work/body.md"); rc=$?
check_rc "reply: a 5xx that landed succeeds" 0 $rc
check "reply: one write" 1 "$(writes)"

# Nothing left by the write: the failure is the POST's, and still one write.
: > "$ARGV_LOG"
echo '{"value": []}' > "$work/pullRequestThreads.json"
out=$(host_pr_comment 7 "$work/body.md" 2>/dev/null); rc=$?
check_rc "pr comment: nothing left by the write reports failure" 1 $rc
check "pr comment: with the write's status" 503 "$(jq -r .status <<<"$out")"
check "pr comment: still one write" 1 "$(writes)"

finish
