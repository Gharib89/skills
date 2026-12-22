#!/usr/bin/env bash
# poll-pr reads each paged host collection once per pass and asks for an author's
# write grade only where its answer prints one (#1654). Driven end to end over
# the real adapters: the Host fake logs adapter functions, so a collection two of
# them each read is visible only in the calls under the adapter, `gh`'s and
# `az`'s, which the fakes here log. Each fixture is the host's raw answer.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/poll-pr.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/tmp"
source tests/gh-fake.sh; gh_fake_install "$work/bin"
export GH_ROUTES=$work/routes GH_JQ=1
# poll-pr's own temp files, so a case can see what it leaves behind.
export TMPDIR=$work/tmp

checkout() { # <dir> <origin url>
  mkdir -p "$1/docs/agents"
  git -C "$1" init -q
  git -C "$1" remote add origin "$2"
  cat > "$1/docs/agents/ship.md" <<'EOF'
## Reviewers

### codex

Login: chatgpt-codex-connector[bot]
Trigger: on-request
Request: comment @codex review
Workflow: native codex
Cap: 3
Gating: no

### vera

Login: vera@contoso.com
Trigger: on-request
Request: None.
Workflow: None.
Cap: 3
Gating: no

## Coding standards
EOF
}
checkout "$work/gh-repo" https://github.com/o/r.git
checkout "$work/ado-repo" https://dev.azure.com/org/proj/_git/repo

r=repos/o/r bot='chatgpt-codex-connector[bot]' sha=9ffa460496e3250311111218d4350b0f666d1372
since=2026-10-07T12:28:13Z
long=$(printf 'x%.0s' $(seq 1 2500))
review() { jq -cn --argjson i "$1" --arg l "$2" --arg t "$3" --arg b "$4" --arg s "$sha" \
  '{id: $i, user: {login: $l}, state: "COMMENTED", commit_id: $s, submitted_at: $t, body: $b}'; }
early=$(review 1 alice 2026-10-07T12:00:00Z "$long")
round=$(review 2 "$bot" 2026-10-07T12:31:04Z "**P1** a finding $long")
gh_route user '{"login":"me"}'
gh_route $r/pulls/7 "$(jq -cn --arg s "$sha" '{number: 7, html_url: "u", title: "t", body: "", head: {sha: $s, ref: "x-7"},
  base: {ref: "main"}, draft: false, state: "open", merged: false, mergeable: true, mergeable_state: "clean"}')"
gh_route $r/commits/$sha/check-runs '{"check_runs":[]}'
gh_route $r/commits/$sha/status '{"statuses":[]}'
gh_route $r/issues/7/comments "$(jq -cn --arg t "$since" '[
  {id: 10, user: {login: "me"}, created_at: $t, updated_at: $t, body: "@codex review", html_url: "u"},
  {id: 11, user: {login: "alice"}, created_at: $t, updated_at: $t, body: "a remark", html_url: "u"}]')"
gh_route $r/issues/7/reactions '[]'
gh_route $r/issues/comments/10/reactions '[]'
gh_route graphql "$(jq -cn --arg b "$bot" 'def thread($i; $l): {id: "n\($i)", isResolved: false, isOutdated: false, path: "a.sh",
    comments: {nodes: [{databaseId: $i, author: {login: $l}, body: "a finding", url: "u"}]}, mine: {nodes: []}, latest: {nodes: []}};
  {data: {repository: {pullRequest: {reviewThreads: {pageInfo: {hasNextPage: false}, nodes: [thread(41; $b), thread(42; "alice")]}}}}}')"
gh_route $r/collaborators/alice/permission '{"user":{"permissions":{"push":true}}}'
gh_route "$r/collaborators/chatgpt-codex-connector%5Bbot%5D/permission" '{"user":{"permissions":{"push":false}}}'

poll() { ( cd "$work/gh-repo" && bash "$mech" 7 --reviewer codex --interval 1 "$@" ); }
reads() { gh_args | grep -c -- "$1"; } # <pattern>
# The reads of one collection, by its endpoint with any query string.
reviews() { reads " $r/pulls/7/reviews[ ?]"; }
comments() { reads " $r/issues/7/comments[ ?]"; }
passes() { reads " $r/pulls/7 "; }

# One pass over a landed round, the request instant asked of the host.
gh_route $r/pulls/7/reviews "[$early,$round]"
gh_reset
out=$(poll --timeout 0 --brief); rc=$?
check "the round lands by the request's own instant" '0 since 2' \
  "$rc $(jq -r '"\(.landed_by) \(.rounds[0].id)"' <<<"$out")"
check "the pass reads the reviews once" '1 1' "$(passes) $(reviews)"
check "and the conversation comments once, the request instant's read included" 1 "$(comments)"
check "the brief prints no writer grade, so it asks for none" 0 "$(reads /permission)"
check "both open threads come back" '["41","42"]' "$(jq -c '[.threads[].id]' <<<"$out")"
[ -z "${SHOW_CALLS:-}" ] || gh_args | cut -c1-110

gh_reset
out=$(poll --timeout 0 --brief --full 2)
check "a clipped round comes back whole when named, off the one read" "2517 1" \
  "$(jq -r '.rounds[0].body | length' <<<"$out") $(reviews)"

# A since instant in hand asks the host for none.
gh_reset
poll --timeout 0 --since "$since" --brief >/dev/null
check "a --since in hand still reads each collection once" '1 1' "$(reviews) $(comments)"

# The full shape prints the grade, so it still asks, once per distinct author.
gh_reset
out=$(poll --timeout 0)
check "the full shape grades each thread's author" '[false,true]' "$(jq -c '[.threads[].writer]' <<<"$out")"
check "asking once per author" 2 "$(reads /permission)"
check "and clips the round past 2000 characters" true \
  "$(jq -c '.reviews.all[1].body | endswith("...[truncated]")' <<<"$out")"

# A later pass reads afresh: a round that posts after the first pass lands. The
# fake logs a call before it reads the route, so the round posts only once the
# second pass has begun; the wait is bounded, so a poll that ends early fails.
gh_route $r/pulls/7/reviews "[$early]"
gh_reset
( for _ in $(seq 1 300); do [ "$(passes)" -lt 2 ] || break; sleep 0.1; done
  printf '%s\n' "[$early,$round]" > "$work/next"
  mv "$work/next" "$GH_ROUTES/${r//\//_}_pulls_7_reviews" ) & later=$!
out=$(poll --timeout 30 --brief); rc=$?
wait "$later"
check "a round posted between passes lands" '0 since' "$rc $(jq -r .landed_by <<<"$out")"
check "more than one pass ran" true "$([ "$(passes)" -ge 2 ] && echo true)"
check "each pass reads the reviews and the comments once" "$(passes) $(passes)" "$(reviews) $(comments)"
check "nothing is left in the temp folder" '' "$(ls "$TMPDIR")"

# A read that failed is not kept: the next reader in the pass asks the host.
rm "$GH_ROUTES/${r//\//_}_issues_7_comments"
gh_route $r/pulls/7/reviews "[$early,$round]"
gh_reset
out=$(poll --timeout 0 --since "$since" --brief); rc=$?
check "failed comments leave the run unavailable and the round landed" '0 since unavailable' \
  "$rc $(jq -r '"\(.landed_by) \(.reviewer_run)"' <<<"$out")"
check "and both readers asked the host, the adapter retrying each once" 4 "$(comments)"

# reflect reads comment bodies alone, so it asks for no writer grade either.
gh_route $r/issues/9/comments '[{"user":{"login":"alice"},"body":"PR: u","created_at":"2026-10-07T12:00:00Z"}]'
gh_reset
out=$( cd "$work/gh-repo" && bash "${mech%/*}/reflect.sh" 9 7 )
check "reflect finds its line and grades no author" 'false 0' "$(jq -r .posted <<<"$out") $(reads /permission)"

# Azure DevOps: a round and an open thread are the same threads collection.
cat > "$work/bin/az" <<'AZ'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$AZ_LOG"
case $* in
  *"account show"*) echo me@contoso.com ;;
  *"repos pr show"*) echo '{"pullRequestId":7,"title":"t","status":"active","mergeStatus":"succeeded","sourceRefName":"refs/heads/x-7",
    "targetRefName":"refs/heads/main","lastMergeSourceCommit":{"commitId":"abc"}}' ;;
  *"policy list"*|*"reviewer list"*) echo '[]' ;;
  *pullRequestStatuses*) echo '{"value":[]}' ;;
  *pullRequestIterations*) echo '{"value":[{"id":1,"createdDate":"2026-10-07T12:00:00Z"}]}' ;;
  *pullRequestThreads*) echo '{"value":[{"id":41,"status":"active","publishedDate":"2026-10-07T12:31:04Z",
    "comments":[{"commentType":"text","content":"a finding","author":{"uniqueName":"vera@contoso.com"}}]}]}' ;;
  *) echo "unexpected az call: $*" >&2; exit 1 ;;
esac
AZ
chmod +x "$work/bin/az"
export AZ_LOG=$work/az-calls
out=$( cd "$work/ado-repo" && bash "$mech" 7 --reviewer vera --since "$since" --timeout 0 --brief ); rc=$?
check "ado: the round lands and its thread is open" '0 since 41' \
  "$rc $(jq -r '"\(.landed_by) \(.threads[0].id)"' <<<"$out")"
check "ado: the pass reads the threads once" 1 "$(grep -c pullRequestThreads "$AZ_LOG")"

finish
