#!/usr/bin/env bash
# `isolate --audit <pr> <branch>` puts an Audit run on a contributor's PR
# branch, whatever its name: the branch is checked out from origin into the
# worktree `audit-pr-<pr>`, `base` is origin's tip of it, and a clean worktree
# at that tip is reused. Only that exact path is the audit's: an issue's
# `*-<pr>` worktree is no clash. Driven over a clone of a local bare origin;
# isolate loads no host adapter. `--report-only` is the audit of a head ship
# cannot push to (a head on a fork, whatever its maintainer-edits setting): the
# PR's head is fetched from origin's `refs/pull/<pr>/head` onto the local branch
# `audit-pr-<pr>`, tracking nothing, so no push of the audit's lands on any
# branch.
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
  g -C "$seed" checkout -q -b fork-side
  g -C "$seed" commit -q --allow-empty -m fork
  g -C "$seed" update-ref refs/pull/13/head HEAD
  g -C "$seed" checkout -q main
  g -C "$seed" branch -q -D fork-side
  git clone -q --bare "$seed" "$tmp/origin.git"
  g -C "$seed" push -q "$tmp/origin.git" refs/pull/13/head:refs/pull/13/head
  git clone -q "$tmp/origin.git" "$tmp/repo"
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }
repo=$tmp/repo
tip=$(git -C "$tmp/origin.git" rev-parse contrib/thing)
fork_tip=$(git -C "$tmp/origin.git" rev-parse refs/pull/13/head)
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

fwt=$repo/.claude/worktrees/audit-pr-13
out=$(cd "$repo" && bash "$m" --audit 13 fork/branch --report-only 2>/dev/null); rc=$?
check_rc "--report-only checks out a fork's head" 0 "$rc"
check "on the local branch audit-pr-13 at the PR's head" "$fwt audit-pr-13 $fork_tip false" \
  "$(jq -r '"\(.worktree) \(.branch) \(.base) \(.reused)"' <<<"$out")"
check "the worktree's HEAD is the PR's head" "$fork_tip" "$(git -C "$fwt" rev-parse HEAD)"
check "the branch tracks nothing, so no push lands on a branch" "" "$(git -C "$fwt" rev-parse --abbrev-ref '@{upstream}' 2>/dev/null)"
check "origin gains no branch" "" "$(git -C "$tmp/origin.git" for-each-ref refs/heads/audit-pr-13)"

out=$(cd "$repo" && bash "$m" --audit 13 fork/branch --report-only 2>/dev/null); rc=$?
check_rc "a clean report-only worktree at the head is reused" 0 "$rc"
check "reused names it" "$fwt true" "$(jq -r '"\(.worktree) \(.reused)"' <<<"$out")"

# The contributor pushes a new head on top (a base merge): the clean worktree
# fast-forwards to it, so the audit re-reads the PR without a second checkout.
{
  g -C "$seed" checkout -q -b fork-next refs/pull/13/head
  g -C "$seed" commit -q --allow-empty -m base-merged
  g -C "$seed" push -q -f "$tmp/origin.git" HEAD:refs/pull/13/head
} >/dev/null 2>&1 || { echo "fixture push failed" >&2; exit 2; }
next_tip=$(git -C "$tmp/origin.git" rev-parse refs/pull/13/head)
out=$(cd "$repo" && bash "$m" --audit 13 fork/branch --report-only 2>/dev/null); rc=$?
check_rc "a new head on top of the worktree's is taken" 0 "$rc"
check "the worktree fast-forwards to it, reused" "$fwt $next_tip true" \
  "$(jq -r '"\(.worktree) \(.base) \(.reused)"' <<<"$out")"
check "the worktree's HEAD is the new head" "$next_tip" "$(git -C "$fwt" rev-parse HEAD)"

g -C "$fwt" commit -q --allow-empty -m local-only
out=$(cd "$repo" && bash "$m" --audit 13 fork/branch --report-only 2>/dev/null); rc=$?
check_rc "a worktree carrying a commit the PR lacks is refused" 1 "$rc"
check "the refusal names it" "worktree exists: $fwt" "$(jq -r .error <<<"$out")"

out=$(cd "$repo" && bash "$m" --audit 14 fork/other --report-only 2>/dev/null); rc=$?
check_rc "a PR whose head origin does not serve is refused" 1 "$rc"
check "the refusal names the ref" "no PR head on origin: refs/pull/14/head" "$(jq -r .error <<<"$out")"

# A read of the PR ref that fails (a dropped connection) is tooling, never the
# refusal above: a git that exits 128 on one call stands in for it, first on
# ls-remote, then on the fetch of a ref ls-remote saw.
git_path=$(printf '%q' "$(command -v git)")
shim() { # <dir> <case pattern matched against "$*">
  mkdir -p "$1"
  printf '#!/usr/bin/env bash\ncase "$*" in %s) exit 128 ;; esac\nexec %s "$@"\n' "$2" "$git_path" > "$1/git"
  chmod +x "$1/git"
}
shim "$tmp/shim-ls" '*ls-remote*'
out=$(cd "$repo" && PATH=$tmp/shim-ls:$PATH bash "$m" --audit 15 fork/third --report-only 2>/dev/null); rc=$?
check_rc "a failed read of the PR ref is tooling" 2 "$rc"
check "the error names the failed read" "cannot read refs/pull/15/head on origin" "$(jq -r .error <<<"$out")"
shim "$tmp/shim-fetch" '*fetch*refs/pull/*'
out=$(cd "$repo" && PATH=$tmp/shim-fetch:$PATH bash "$m" --audit 13 fork/branch --report-only 2>/dev/null); rc=$?
check_rc "a failed fetch of a PR ref origin serves is tooling" 2 "$rc"
check "the error names the failed fetch" "git fetch refs/pull/13/head failed" "$(jq -r .error <<<"$out")"

for bad in "--audit x contrib/thing" "--audit 12" "--audit 12 contrib/thing --in-place" "none feat x --audit 12" "none feat x --report-only" "7 feat x --rework --report-only"; do
  # shellcheck disable=SC2086 # each case is a word list
  (cd "$repo" && bash "$m" $bad >/dev/null 2>&1); rc=$?
  check_rc "usage error: $bad" 2 "$rc"
done

finish
