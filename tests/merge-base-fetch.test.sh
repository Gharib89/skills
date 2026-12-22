#!/usr/bin/env bash
# merge's step 4 brings the local base up to the merge with one fetch (#1659):
# the pull, or the ref update where no checkout holds the base, fetches it
# itself. Counted off git's own trace (`built-in: git fetch`, which a pull's
# child fetch prints too), on a PR the host already reports merged, so
# the freshness fetch before a merge call is not in the count.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/merge-lib.sh

# advance: origin's main gains a commit, the squash landing; prints it.
advance() { git -C "$work/seed" -c user.name=t -c user.email=t@t commit -q --allow-empty -m squash && git -C "$work/seed" push -q "$origin" main && git -C "$work/seed" rev-parse HEAD; }
# teardown: merge's steps after an already merged PR, its fetches in $fetches.
teardown() {
  reset; push_at "$A"; pr 1 merged "$A"; rm -f "$work/trace"
  out=$(GIT_TRACE=$work/trace run 7 none "$A" 2>"$work/err"); rc=$?
  fetches=$(grep -c 'built-in: git fetch' "$work/trace")
}

M=$(advance); teardown
check_rc "a base no checkout holds: the teardown succeeds" 0 "$rc"
check "the local base is at the merge" "$M" "$(g rev-parse refs/heads/main)"
check "origin's tracking ref is too" "$M" "$(g rev-parse refs/remotes/origin/main)"
check "after one fetch" 1 "$fetches"

g worktree add -q "$work/holder" main
M=$(advance); teardown
check_rc "a base a worktree holds: the teardown succeeds" 0 "$rc"
check "the holder is fast-forwarded to the merge" "$M" "$(git -C "$work/holder" rev-parse HEAD)"
check "origin's tracking ref follows" "$M" "$(g rev-parse refs/remotes/origin/main)"
check "after one fetch, the pull's own" 1 "$fetches"

git -C "$work/holder" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "local only"
L=$(git -C "$work/holder" rev-parse HEAD); M=$(advance); teardown
check_rc "a diverged base is a false step" 1 "$rc"
check "reported not updated" false "$(jq -r .base_updated <<<"$out")"
check "and kept as it was" "$L" "$(git -C "$work/holder" rev-parse HEAD)"

g worktree remove --force "$work/holder"; g branch -q -D main
M=$(advance); teardown
check_rc "no local base: the teardown succeeds" 0 "$rc"
check "and origin's tracking ref is still brought to the merge" "$M" "$(g rev-parse refs/remotes/origin/main)"
check "by one fetch" 1 "$fetches"

finish
