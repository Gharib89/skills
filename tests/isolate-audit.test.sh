#!/usr/bin/env bash
# `isolate --audit <pr> <branch>` puts an Audit run on a contributor's PR
# branch, whatever its name: the branch is checked out from origin into the
# worktree `audit-pr-<pr>`, `base` is origin's tip of it, and a clean worktree
# at that tip is reused. Only that exact path is the audit's: an issue's
# `*-<pr>` worktree is no clash. Driven over a clone of a local bare origin;
# isolate loads no host adapter.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

m=$PWD/skills/ship-run/scripts/isolate.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
g() { git -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }

seed=$tmp/seed
{
  git init -q -b main "$seed"
  g -C "$seed" commit -q --allow-empty -m one
  g -C "$seed" checkout -q -b contrib/thing
  g -C "$seed" commit -q --allow-empty -m pr
  g -C "$seed" checkout -q main
  git clone -q --bare "$seed" "$tmp/origin.git"
  git clone -q "$tmp/origin.git" "$tmp/repo"
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }
repo=$tmp/repo
tip=$(git -C "$tmp/origin.git" rev-parse contrib/thing)
wt=$repo/.claude/worktrees/audit-pr-12

# An issue's worktree ending in the PR's number is not the audit's.
mkdir -p "$repo/.claude/worktrees/other-12"

out=$(cd "$repo" && bash "$m" --audit 12 contrib/thing 2>/dev/null); rc=$?
check_rc "isolate --audit exits ok with no worktree" 0 "$rc"
check "the worktree is new, on the PR's branch at origin's tip" "$wt contrib/thing $tip false" \
  "$(jq -r '"\(.worktree) \(.branch) \(.base) \(.reused)"' <<<"$out")"
check "the worktree's HEAD is the tip" "$tip" "$(git -C "$wt" rev-parse HEAD)"
check "the branch tracks origin's" origin/contrib/thing "$(git -C "$wt" rev-parse --abbrev-ref '@{upstream}')"

out=$(cd "$repo" && bash "$m" --audit 12 contrib/thing 2>/dev/null); rc=$?
check_rc "a clean worktree at the tip is reused" 0 "$rc"
check "reused names the same worktree" "$wt true" "$(jq -r '"\(.worktree) \(.reused)"' <<<"$out")"

touch "$wt/dirty"
out=$(cd "$repo" && bash "$m" --audit 12 contrib/thing 2>/dev/null); rc=$?
check_rc "a dirty worktree is refused" 1 "$rc"
check "the refusal names it" "worktree exists: $wt" "$(jq -r .error <<<"$out")"

out=$(cd "$repo" && bash "$m" --audit 13 fork/branch 2>/dev/null); rc=$?
check_rc "a branch origin lacks (a fork's head) is refused" 1 "$rc"
check "the refusal names the branch" "no PR branch on origin: fork/branch" "$(jq -r .error <<<"$out")"

for bad in "--audit x contrib/thing" "--audit 12" "--audit 12 contrib/thing --in-place" "none feat x --audit 12"; do
  # shellcheck disable=SC2086 # each case is a word list
  (cd "$repo" && bash "$m" $bad >/dev/null 2>&1); rc=$?
  check_rc "usage error: $bad" 2 "$rc"
done

finish
