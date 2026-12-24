#!/usr/bin/env bash
# merge: the base freshness step, and the trial merge a profile may take in place of the catch-up. Sourced by ../merge.sh, never run.
# shellcheck disable=SC2034,SC2154 # variables the sourcing script sets and reads

# prove_fresh, in the checkout that holds the run's branch, before anything is
# squashed: attended, merge the base in, re-run the local gate and come back to
# the merge gate; unattended, hand back. A PR that is already merged stops short
# of it: its branch is behind a base its own squash advanced, and the run still
# owes the cleanup steps.
# The gated SHA is what lands, so it is the one compared, against the PR's own
# target freshly fetched here: the checkout's HEAD may carry unpushed commits
# the published head lacks, and a failed fetch leaves only a cached ref, which
# is no answer (#1342).
#
# Under the profile's `Behind base: merge` a behind head passes when a trial
# merge with that base has no conflict (#1731), and `behind_base` is set to
# {behind, base} for the answer. `git merge-tree` writes objects alone: no
# worktree, index or branch. It exits 1 on a conflict and also on a commit it
# cannot read, and only the conflict prints a tree, so an exit 1 without one is
# a trial that never ran.
# Reads wt, base, gated, profile, pr and run_id.
prove_fresh() {
  local tip behind fresh stale tree rc
  git -C "${wt:-.}" fetch -q origin "+refs/heads/$base:refs/remotes/origin/$base" >/dev/null 2>&1 \
    || ship_tooling "cannot fetch origin/$base, so freshness is unknown: restore access to origin and re-run"
  # One commit for the count and the trial merge: another session's fetch can move the ref between them.
  tip=$(git -C "${wt:-.}" rev-parse --verify -q "refs/remotes/origin/$base^{commit}") \
    && behind=$(git -C "${wt:-.}" rev-list --count "$gated..$tip" 2>/dev/null) \
    || ship_tooling "cannot compare $gated with origin/$base"
  fresh=$(jq -cn --argjson n "$behind" --arg b "origin/$base" '{fresh: ($n == 0), behind: $n, base: $b}')
  stale=$(ship_stale_base_reason "$fresh")
  [ -n "$stale" ] || return 0
  if [ "$(ship_behind_base "$profile")" = merge ]; then
    tree=$(git -C "${wt:-.}" merge-tree --write-tree --no-messages "$gated" "$tip"); rc=$?
    [ -n "$tree" ] && [ "$rc" -le 1 ] || ship_tooling "cannot trial-merge $gated with origin/$base"
    if [ "$rc" -eq 0 ]; then behind_base=$(jq -c 'del(.fresh)' <<<"$fresh"); return 0; fi
    stale+=", and it conflicts with the base"
  fi
  ship_refuse "$stale" "merge the base in, re-run the local gate and ci-wait $pr --save $run_id on the new head, then come back to the merge gate for gate summary"
}
