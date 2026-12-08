#!/usr/bin/env bash
# live-run-ship: the audit path, an Audit run (ADR 0025) of a contributor's PR.
# Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2154 # variables the sourcing script sets and reads
#
# On the happy path's issue the driver plays the contributor: a commit adding
# `sub` to calc.sh, pushed on `contrib/sub-<issue>`, a branch no Ship run names,
# and a PR from it to main whose body closes the issue. One claude process,
# attended as an Audit run is, then gets `/ship-run --audit <pr>` and, once that
# run's result is in, the owner's word `merge`, both over stream-json, so the
# skill and its hooks are still loaded for the merge: a `claude --resume` drops
# both (#1536). live-run-checks.sh --audit judges what it leaves: the PR still
# open when the owner's word was sent and merged after it, a `human` admission
# in the Run file `ship-audit-pr-<pr>`, no claim on the issue, and the audit's
# worktree and local branch gone.
#
# The merge lands on the fixture's main, so reset_host puts main back on the
# seed tag's commit, a forced ref update, while seed_sha is set; a driver killed
# before it leaves main off seed, and the next live run refuses to start.
# Sets attempt's pr to the contributor's PR, which a merge takes off the open list.
# shellcheck disable=SC2034 # pid is stream_start's and stream_end's, seed_sha reset_host's
audit_run() { # <co> <budget>
  local co=$1 branch=contrib/sub-$issue line stage=audit in out pid wt=false br=false merged early=null rc wts
  local g=(git -c user.name=contributor -c user.email=contributor@example.invalid -c commit.gpgsign=false)
  seed_sha=$(git -C "$co" rev-parse -q --verify 'seed^{commit}') || unavailable "no seed tag in the fixture copy"
  # Pushed from a worktree removed with its branch, so the audit's own checkout
  # of that branch is the only one the checks can find.
  { "${g[@]}" -C "$co" worktree add -q -b "$branch" "$co.contrib" origin/main \
      && printf '\nsub() { echo $(( $1 - $2 )); }\n' >> "$co.contrib/calc.sh" \
      && git -C "$co.contrib" add calc.sh && "${g[@]}" -C "$co.contrib" commit -qm 'feat: add sub to calc.sh' \
      && git -C "$co.contrib" push -q origin "HEAD:refs/heads/$branch" \
      && git -C "$co" worktree remove --force "$co.contrib" && git -C "$co" branch -q -D "$branch"; } >/dev/null 2>&1 \
    || unavailable "cannot push the contributor's branch $branch"
  pr=$(gh api "repos/$repo/pulls" -f title="$happy_title" -f head="$branch" -f base=main \
    -f body="Closes #$issue"$'\n\nAdds `sub` to calc.sh.' --jq .number) && [ -n "$pr" ] \
    || unavailable "cannot open the contributor's PR from $branch"
  run_key=audit-pr-$pr
  stream_start "$co" "$2"
  say "$in" "/ship-run --audit $pr"
  : > "$co.stream"
  while IFS= read -r line <&"$out"; do
    printf '%s\n' "$line" >> "$co.stream"
    [ "$(jq -r '.type? // empty' <<<"$line" 2>/dev/null)" = result ] || continue
    # The owner's word answers the audit's own result; a cap or an error there ends the run.
    if [ "$stage" = audit ] && [ "$(jq -r .is_error <<<"$line")" != true ]; then
      early=$(gh api "repos/$repo/pulls/$pr" --jq '.merged == true') || unavailable "cannot read PR #$pr"
      say "$in" merge; stage=merge
    else
      exec {in}>&-; stage='closed'
    fi
  done
  stream_end "$co" "$stage"; rc=$?
  merged=$(gh api "repos/$repo/pulls/$pr" --jq '.merged == true') || unavailable "cannot read PR #$pr"
  # Captured before grep reads it, so a failed list is no clean bill.
  wts=$(git -C "$co" worktree list --porcelain) || unavailable "cannot list the fixture copy's worktrees"
  grep -q "^worktree .*/$run_key\$" <<<"$wts" && wt=true
  git -C "$co" show-ref -q --verify "refs/heads/$branch" && br=true
  jq -n --argjson p "$pr" --argjson m "$merged" --argjson e "$early" --argjson w "$wt" --argjson b "$br" --arg br "$branch" \
    '{pr: $p, merged: $m, merged_before_word: $e, worktree_left: $w, branch_left: $b, branch: $br}' > "$co.extra.json"
  return "$rc"
}
