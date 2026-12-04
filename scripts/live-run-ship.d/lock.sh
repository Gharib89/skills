#!/usr/bin/env bash
# live-run-ship: the fixture lock that serializes live runs, and the sweep it guards. Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2034,SC2154 # variables the sourcing script sets and reads
# The fixture lock: one live run on $repo at a time, across machines and cloud
# clones, so no run selects, sweeps or judges another's issue (#1530). It is the
# ref refs/live-run/lock, at a commit on main's tree whose message names the
# holder and whose committer date, set by GitHub, is when it was last taken or
# refreshed. Creating a ref that exists fails, so of two drivers starting
# together one wins. A PATCH is no compare-and-swap (one moved this ref to an
# unrelated commit with force=false, measured 2026-12-04), so an expired lock
# goes to the one driver that creates refs/live-run/took-<its sha>. A lock not
# refreshed for two attempts' wall clock plus ten minutes has outlived any
# attempt, stranger-thread's two sessions included, and is expired.
lock_ref=live-run/lock lock_sha="" took_ref=""
lock_ttl=$(( 2 * (wall_cap + 60) + 600 ))
# The lock's sha, nothing where no lock is held; returns 2 when the read fails.
lock_read() {
  gh api "repos/$repo/git/matching-refs/$lock_ref" --jq ".[] | select(.ref == \"refs/$lock_ref\") | .object.sha" || return 2
}
# A new commit naming this driver, for the lock to point at.
lock_commit() {
  gh api "repos/$repo/git/commits" -f "message=live-run lock: ${tmp##*/} on $(hostname)" \
    -f "tree=$(git -C "$base" rev-parse 'origin/main^{tree}')" --jq .sha
}
# Take the lock, or exit unavailable: a fresh lock is another driver's run.
lock_take() {
  local c held date who
  c=$(lock_commit) || unavailable "cannot write the fixture lock on $repo"
  if gh api "repos/$repo/git/refs" -f "ref=refs/$lock_ref" -f "sha=$c" >/dev/null 2>&1; then lock_sha=$c; return; fi
  held=$(lock_read) && [ -n "$held" ] || unavailable "cannot take the fixture lock on $repo"
  IFS=$'\t' read -r date who < <(gh api "repos/$repo/git/commits/$held" --jq '[.committer.date, .message] | @tsv')
  [ -n "${who:-}" ] || unavailable "cannot read the fixture lock on $repo"
  [ $(( $(date +%s) - $(jq -rn --arg d "$date" '$d | fromdateiso8601') )) -gt "$lock_ttl" ] \
    || unavailable "the fixture is locked by $who, last refreshed $date"
  gh api "repos/$repo/git/refs" -f "ref=refs/live-run/took-$held" -f "sha=$c" >/dev/null 2>&1 \
    || unavailable "another driver is taking over the expired fixture lock"
  took_ref=live-run/took-$held
  # Re-read: a driver that read the same expired lock may have taken it over
  # and released it since, freeing the took- ref for this one.
  [ "$(lock_read)" = "$held" ] && gh api -X PATCH "repos/$repo/git/refs/$lock_ref" -f "sha=$c" -F force=true >/dev/null \
    || unavailable "cannot take over the expired fixture lock"
  lock_sha=$c
  echo "live-run: took over the fixture lock from $who, last refreshed $date" >&2
}
# Before each attempt: the lock still this driver's, its date moved to now.
lock_refresh() {
  local c
  [ "$(lock_read)" = "$lock_sha" ] || unavailable "the fixture lock is unread or no longer this driver's"
  c=$(lock_commit) && gh api -X PATCH "repos/$repo/git/refs/$lock_ref" -f "sha=$c" -F force=true >/dev/null \
    || unavailable "cannot refresh the fixture lock on $repo"
  lock_sha=$c
}
# On exit: delete the lock where it is still this driver's, and its took- ref.
# A failure is said on stderr; the lock then expires on its own.
lock_release() {
  [ -z "$took_ref" ] || gh api -X DELETE "repos/$repo/git/refs/$took_ref" >/dev/null \
    || echo "live-run: refs/$took_ref not deleted" >&2
  [ -n "$lock_sha" ] || return 0
  if [ "$(lock_read)" != "$lock_sha" ]; then
    echo "live-run: the fixture lock is unread or no longer this driver's; left in place" >&2
  elif ! gh api -X DELETE "repos/$repo/git/refs/$lock_ref" >/dev/null; then
    echo "live-run: the fixture lock was not released; it expires after $lock_ttl s" >&2
  fi
}

# Under the lock, before the first issue is filed: close every open issue a live
# run marked, with its PRs and branches, by reset_host's rules. A driver killed
# past its EXIT trap (SIGKILL) leaves them, and a no-issue run would select one.
sweep_host() {
  local n marked
  marked=$(gh api --paginate "repos/$repo/issues?state=open&per_page=100" \
    --jq '.[] | select(.pull_request == null and ((.body // "") | contains("<!-- live-run:"))) | .number') \
    || unavailable "the sweep could not list the open issues on $repo"
  for n in $marked; do
    issue=$n
    reset_host || unavailable "the sweep could not close #$n and what it left"
    echo "live-run: swept #$n" >&2
    issue="" run_heads=""
  done
}
# The open, unassigned ready-for-agent issues, each one a no-issue run would
# select before the driver's.
ready_issues() {
  gh api --paginate "repos/$repo/issues?state=open&labels=ready-for-agent&per_page=100" \
    --jq '.[] | select(.pull_request == null and .assignees == [] and any(.labels[]; .name == "ready-for-agent")) | .number'
}
