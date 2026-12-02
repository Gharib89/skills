#!/usr/bin/env bash
# `cleanup` also removes the run's record: ship-<issue> and scratch-<issue> under
# the record root, after the worktree goes. Driven over a fixture repo with
# a worktree in the `<repo>/.claude/worktrees/<type>-<slug>-<issue>` layout the mechanic
# globs, under a throwaway XDG_STATE_HOME; cleanup loads no host adapter, so
# nothing reaches one.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

c=$PWD/skills/ship-run/scripts/cleanup.sh
r=$PWD/skills/ship-run/scripts/run-file.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT

repo=$tmp/repo
git init -q -b main "$repo"
g() { git -C "$repo" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
g commit -q --allow-empty -m one
g update-ref refs/remotes/origin/main HEAD
export XDG_STATE_HOME=$tmp/state

mk() { # mk <issue>: a worktree, a branch and a record for the issue
  g worktree add -q "$repo/.claude/worktrees/feat-$1" -b "feat/x-$1"
  root=$(dirname "$(cd "$repo" && bash "$r" init "$1" | jq -r .scratch)")
  echo "scratch" > "$root/scratch-$1/note"
}

mk 7
out=$(cd "$repo" && bash "$c" 7 2>/dev/null); rc=$?
check_rc "cleanup exits ok" 0 "$rc"
check "the record sat under the state directory" "$XDG_STATE_HOME/ship" "$(dirname "$root")"
check "the JSON says the record was removed" removed "$(jq -r .record <<<"$out")"
check "the run file is gone" no "$([ -e "$root/ship-7" ] && echo yes || echo no)"
check "the scratch directory is gone" no "$([ -e "$root/scratch-7" ] && echo yes || echo no)"
check "the worktree is still removed" no "$([ -e "$repo/.claude/worktrees/feat-7" ] && echo yes || echo no)"
check "the worktree fields are unchanged" "$repo/.claude/worktrees/feat-7 feat/x-7 true true" \
  "$(jq -r '[.worktree, .branch, .worktree_removed, .branch_deleted] | join(" ")' <<<"$out")"

# Another issue's record is not this issue's to remove.
mk 8; mk 9
( cd "$repo" && bash "$c" 8 >/dev/null 2>&1 )
check "another issue's record stays" yes "$([ -f "$root/ship-9/run.md" ] && [ -d "$root/scratch-9" ] && echo yes || echo no)"

# Cleanup run from inside the worktree whose record it removes: the record
# lives outside every checkout, so the worktree's removal is not in its way.
out=$(cd "$repo/.claude/worktrees/feat-9" && bash "$c" 9 2>/dev/null)
check "cleanup from inside the worktree removes the record" removed "$(jq -r .record <<<"$out")"

# No record to remove is none, and not a failure: the answer carries no false
# for a caller to read as a step to re-run.
out=$(cd "$repo" && bash "$c" 55 2>/dev/null); rc=$?
check "an issue with no record answers none" none "$(jq -r .record <<<"$out")"
check "and the JSON holds no false" 0 "$(jq '[.. | select(. == false)] | length' <<<"$out")"
check "and the old boolean key is gone" false "$(jq 'has("record_removed")' <<<"$out")"
check_rc "and exits ok" 0 "$rc"

# `none` is the task-spec run's suffix, not an issue: its record is left to the
# run that names it.
( cd "$repo" && bash "$r" init none >/dev/null )
out=$(cd "$repo" && bash "$c" none fix/absent-none 2>/dev/null)
check "none answers none" none "$(jq -r .record <<<"$out")"
check "none leaves its record" yes "$([ -f "$root/ship-none/run.md" ] && echo yes || echo no)"

# With a failing cksum the record root cannot be named: a failed step, not
# `none`, since a record may well exist.
badck=$tmp/badck; mkdir -p "$badck"
printf '#!/bin/sh\nexit 1\n' > "$badck/cksum"; chmod +x "$badck/cksum"
mk 13
out=$(cd "$repo" && PATH=$badck:$PATH bash "$c" 13 2>/dev/null); rc=$?
check "a failing cksum answers failed" failed "$(jq -r .record <<<"$out")"
check_rc "and cleanup exits 1" 1 "$rc"
check "and the record is left in place" yes "$([ -f "$root/ship-13/run.md" ] && echo yes || echo no)"

# A record that will not come off is a failed step: the answer says so and the
# exit is 1. A read-only record root stops the removal; root ignores the mode.
if [ "$(id -u)" -ne 0 ]; then
  mk 12
  chmod 555 "$root"
  out=$(cd "$repo" && bash "$c" 12 2>/dev/null); rc=$?
  chmod 755 "$root"
  check "a record that will not come off answers failed" failed "$(jq -r .record <<<"$out")"
  check_rc "and cleanup exits 1" 1 "$rc"
  check "the worktree is still torn down" no "$([ -e "$repo/.claude/worktrees/feat-12" ] && echo yes || echo no)"
else
  skipped "a read-only record root does not stop root"
fi

# With no worktree (an in-place run), the branch is found by isolate's
# `<type>/<slug>-<issue>` shape. A branch that only shares a numeric tail is
# another issue's, and a hand-made branch with no `<type>/` is not ship's.
g branch fix/some-slug-42; g branch feat/x-142
out=$(cd "$repo" && bash "$c" 42 2>/dev/null); rc=$?
check_rc "cleanup with no worktree exits ok" 0 "$rc"
check "the JSON names the branch it deleted" "fix/some-slug-42 true" \
  "$(jq -r '[.branch, .branch_deleted] | join(" ")' <<<"$out")"
check "the branch is gone" "" "$(g branch --list fix/some-slug-42)"
check "a branch sharing only the numeric tail stays" "  feat/x-142" "$(g branch --list feat/x-142)"
g branch my-notes-43
out=$(cd "$repo" && bash "$c" 43 2>/dev/null)
check "a hand-made branch with no <type>/ is not named" "null" "$(jq -r .branch <<<"$out")"
check "and stays" "  my-notes-43" "$(g branch --list my-notes-43)"
# `none` keeps its record, but the branch it is given is torn down like any other.
g branch fix/task-none
out=$(cd "$repo" && bash "$c" none fix/task-none 2>/dev/null)
check "the task-spec run's branch is found by name" "fix/task-none true" \
  "$(jq -r '[.branch, .branch_deleted] | join(" ")' <<<"$out")"
check "and is gone" "" "$(g branch --list fix/task-none)"
# The branch it finds is still refused while the main checkout has it out.
g switch -q -c fix/y-77
out=$(cd "$repo" && bash "$c" 77 2>"$tmp/err"); rc=$?
g switch -q main
check_rc "a branch checked out in the main checkout fails cleanup" 1 "$rc"
check "and is named, not deleted" "fix/y-77 false" "$(jq -r '[.branch, .branch_deleted] | join(" ")' <<<"$out")"
check "and the refusal says why" "branch fix/y-77 is checked out in the main checkout; switch off it first" "$(cat "$tmp/err")"

# A host names its own worktree folder (T3: `<slug>-<hex>`), so the worktree is
# found by the branch it holds, not by its folder.
g worktree add -q "$tmp/t3-feat-x-51889a21" -b feat/x-1341
out=$(cd "$tmp/t3-feat-x-51889a21" && bash "$c" 1341 2>/dev/null); rc=$?
check_rc "a host-named worktree is cleaned up, exit ok" 0 "$rc"
check "the JSON names its folder, branch and both removals" "$tmp/t3-feat-x-51889a21 feat/x-1341 true true"   "$(jq -r '[.worktree, .branch, .worktree_removed, .branch_deleted] | join(" ")' <<<"$out")"
check "the folder is gone" no "$([ -e "$tmp/t3-feat-x-51889a21" ] && echo yes || echo no)"
check "the branch is gone" "" "$(g branch --list feat/x-1341)"
# A branch with no `<type>/`, held by another worktree, is not ship's to remove.
g worktree add -q "$tmp/hand-made" -b my-notes-1342
out=$(cd "$repo" && bash "$c" 1342 2>/dev/null)
check "a hand-made branch held by a worktree is not named" "null null" \
  "$(jq -r '[.worktree, .branch] | map(. // "null") | join(" ")' <<<"$out")"
check "and its worktree stays" yes "$([ -d "$tmp/hand-made" ] && echo yes || echo no)"
# Nothing found for the run: no removal is claimed.
out=$(cd "$repo" && bash "$c" 1343 2>/dev/null); rc=$?
check "no worktree found is not reported removed" null "$(jq -r '.worktree_removed' <<<"$out")"
check_rc "and exits ok" 0 "$rc"

# A registered worktree whose folder is already gone is pruned first: no removal
# is claimed and its branch goes as a bare branch.
g worktree add -q "$tmp/gone" -b feat/x-1344
rm -rf "$tmp/gone"
out=$(cd "$repo" && bash "$c" 1344 2>/dev/null); rc=$?
check_rc "a worktree whose folder is gone exits ok" 0 "$rc"
check "no removal is claimed and the branch is deleted" "null feat/x-1344 true" \
  "$(jq -r '[.worktree_removed, .branch, .branch_deleted] | map(tostring) | join(" ")' <<<"$out")"
check "and the branch is gone" "" "$(g branch --list feat/x-1344)"
# A failed worktree list is a tooling error, never "no worktree".
realgit=$(command -v git); badgit=$tmp/badgit; mkdir -p "$badgit"
printf '#!/bin/sh\n[ "$3" = worktree ] && [ "$4" = list ] && exit 1\nexec %s "$@"\n' "$realgit" > "$badgit/git"; chmod +x "$badgit/git"
g worktree add -q "$tmp/t3-keep" -b feat/x-1345
PATH=$badgit:$PATH bash -c 'cd "$1" && bash "$2" 1345' _ "$repo" "$c" >/dev/null 2>&1; rc=$?
check_rc "a failed worktree list exits 2" 2 "$rc"
check "and nothing is removed" yes "$([ -d "$tmp/t3-keep" ] && echo yes || echo no)"

finish
