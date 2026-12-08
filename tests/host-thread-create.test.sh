#!/usr/bin/env bash
# host_pr_thread_create in both real adapters, each against a fake CLI on PATH:
# the thread a report-only audit opens sits on <line> of <path> as the PR's
# head has it. GitHub gets a review comment pinned to the head (commit_id,
# side RIGHT, no in_reply_to); Azure DevOps an active thread whose
# threadContext names the file, rooted at `/`, and the line on the source side.
# A refused post fails with the host's status. The GitHub payload is pretty
# JSON, several lines in the fake's log, so it is read from its call's first
# line to the next call's.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT
body=$work/body.md; printf 'The retry never stops.\n' > "$body"

(
  source tests/gh-fake.sh
  SHIP_OWNER=owner SHIP_REPO=repo
  source skills/ship-run/scripts/_lib.sh
  source skills/ship-run/scripts/host/github.sh
  sleep() { :; }
  mkdir -p "$work/gh"; gh_fake_install "$work/gh"

  gh_reset; export GH_BODY=me
  host_pr_thread_create 7 abc1234 src/app.ts 42 "$body" >/dev/null; check_rc "github: a thread posts" 0 $?
  check "github: the post is a review comment on the PR" "-X POST repos/owner/repo/pulls/7/comments" \
    "$(sed -n 2p "$GH_LOG.args" | grep -o -- '-X POST repos/owner/repo/pulls/7/comments')"
  check "github: pinned to the head's line, on the head's side" \
    '{"body":"The retry never stops.\n","commit_id":"abc1234","path":"src/app.ts","line":42,"side":"RIGHT"}' \
    "$(awk -F'\t' '/^[0-9]+\t/ { on = ($1 == 2); sub(/^[0-9]+\t/, "") } on' "$GH_LOG" | jq -c .)"

  gh_reset; export GH_STATUS_SEQ="200 422 404"
  out=$(host_pr_thread_create 7 abc1234 src/app.ts 42 "$body" 2>/dev/null); rc=$?
  check_rc "github: a refused post fails" 1 "$rc"
  check "github: with the post's status" 422 "$(jq -r .status <<<"$out")"
  finish
) || exit 1

export ARGV_LOG=$work/argv BODY_LOG=$work/sent
mkdir -p "$work/az"
cat > "$work/az/az" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$ARGV_LOG"
prev=
for a in "$@"; do
  case $prev in --in-file) cat "${a#@}" >> "$BODY_LOG" ;; esac
  prev=$a
done
if [ -n "${FAKE_AZ_FAIL:-}" ]; then
  printf 'DEBUG: urllib3.connectionpool: https://dev.azure.com:443 "POST /x?api-version=7.1 HTTP/1.1" %s 42\nINFO: Response status: %s\n' \
    "$FAKE_AZ_FAIL" "$FAKE_AZ_FAIL" >&2
  echo 'ERROR: rejected' >&2
  exit 1
fi
echo '{"id": 41, "comments": [{"id": 1}], "value": []}'
FAKE
chmod +x "$work/az/az"
PATH=$work/az:$PATH
SHIP_ORG_URL=https://dev.azure.com/org SHIP_PROJECT=proj SHIP_REPO=repo
source skills/ship-run/scripts/_lib.sh
source skills/ship-run/scripts/host/ado.sh
sleep() { :; }

: > "$ARGV_LOG"; : > "$BODY_LOG"
out=$(host_pr_thread_create 7 abc1234 src/app.ts 42 "$body"); rc=$?
check_rc "ado: a thread posts" 0 "$rc"
check "ado: it answers the thread id as a string, with its discussion url" '"41" true' \
  "$(jq -r '"\(.id | tojson) \(.url | endswith("?discussionId=41"))"' <<<"$out")"
check "ado: an active thread on the file's line, source side" \
  '{"comments":[{"parentCommentId":0,"content":"The retry never stops.\n","commentType":1}],"status":"active","threadContext":{"filePath":"/src/app.ts","rightFileStart":{"line":42,"offset":1},"rightFileEnd":{"line":42,"offset":1}}}' \
  "$(jq -c . "$BODY_LOG")"

: > "$ARGV_LOG"; : > "$BODY_LOG"; export FAKE_AZ_FAIL=403
out=$(host_pr_thread_create 7 abc1234 src/app.ts 42 "$body" 2>/dev/null); rc=$?
unset FAKE_AZ_FAIL
check_rc "ado: a refused post fails" 1 "$rc"
check "ado: with the post's status" 403 "$(jq -r .status <<<"$out")"

finish
