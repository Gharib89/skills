#!/usr/bin/env bash
# post-thread driven end to end over the Host fake (tests/host-fake.sh), under a
# GitHub origin and an Azure DevOps origin: a report-only audit (a fork's head
# it cannot push to) posts each finding as a review thread on the PR's head.
# The subject is the mechanic's envelope: the PR's head read first and handed to
# the host with the path, line and a marked copy of the body; a thread that
# landed answers {pr, path, line, id, url}; a refused post exits 1 with the
# host's status; a PR whose head does not read posts nothing.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
T=$'\t'  # the calls log separates arguments with a tab

mech=$PWD/skills/ship-run/scripts/post-thread.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo; export SHIP_FAKE=$work/fake
mkdir -p "$repo" "$SHIP_FAKE"
git -C "$repo" init -q
export SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh

body=$work/body.md
printf 'The retry loop never stops on a 4xx.\n' > "$body"

run()   { ( cd "$repo" && bash "$mech" 7 src/app.ts 42 --body-file "$body" 2>/dev/null ); }
reset() {
  rm -f "$SHIP_FAKE"/*
  printf '{"head_sha": "abc1234", "fork": {"repo": "them/repo", "maintainer_edits": false}}\n' > "$SHIP_FAKE/host_pr_get.1.json"
  printf '{"id": "901", "url": "https://example.invalid/pull/7#r901"}\n' > "$SHIP_FAKE/host_pr_thread_create.1.json"
}

for origin in https://github.com/owner/repo.git https://dev.azure.com/org/proj/_git/repo; do
  git -C "$repo" remote remove origin 2>/dev/null
  git -C "$repo" remote add origin "$origin"
  h=${origin#https://}; h=${h%%/*}

  reset
  out=$(run); rc=$?
  check_rc "$h: a thread that lands exits 0" 0 "$rc"
  check "$h: it answers the PR, path, line, thread id and url" \
    '{"pr":7,"path":"src/app.ts","line":42,"id":"901","url":"https://example.invalid/pull/7#r901"}' "$(jq -c . <<<"$out")"
  check "$h: the head is read, then the thread is posted on it" \
    "host_pr_get${T}7
host_pr_thread_create${T}7${T}abc1234${T}src/app.ts${T}42" "$(cut -f1-5 "$SHIP_FAKE/calls")"
  # The host gets a marked copy of the body, so a temp file's path, never $body.
  check "$h: the body handed over is a marked copy" no \
    "$(grep -q "$body" "$SHIP_FAKE/calls" && echo yes || echo no)"

  reset
  : > "$SHIP_FAKE/host_pr_thread_create.1.fail"
  printf '422' > "$SHIP_FAKE/host_pr_thread_create.1.status"
  rm -f "$SHIP_FAKE/host_pr_thread_create.1.json"
  out=$(run); rc=$?
  check_rc "$h: a refused post exits 1" 1 "$rc"
  check "$h: and carries the host's status" '422' "$(jq -r .status <<<"$out")"

  reset
  : > "$SHIP_FAKE/host_pr_get.1.fail"
  out=$(run); rc=$?
  check_rc "$h: a PR whose head does not read exits 2" 2 "$rc"
  check "$h: and posts nothing" 0 "$(grep -c '^host_pr_thread_create' "$SHIP_FAKE/calls")"
done

for bad in "7 src/app.ts 0 --body-file $body" "7 src/app.ts x --body-file $body" "7 src/app.ts 42" \
  "7 src/app.ts 4a --body-file $body" "7 src/app.ts -1 --body-file $body" "7 src/app.ts 042 --body-file $body" \
  "7 src/app.ts '' --body-file $body" "7 src/app.ts '42 ' --body-file $body" \
  "7 '' 42 --body-file $body" "x src/app.ts 42 --body-file $body" "7 src/app.ts 42 --body-file $work/missing"; do
  out=$(cd "$repo" && eval bash "$mech" "$bad" 2>/dev/null); rc=$?
  check_rc "usage error: $bad" 2 "$rc"
done

finish
