#!/usr/bin/env bash
# live-run-ship: the fixture lock that serializes live runs, and the sweep it guards. Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2034,SC2154 # variables the sourcing script sets and reads
# The fixture lock: one live run on $repo at a time, across machines and cloud
# clones, so no run selects, sweeps or judges another's issue (#1530). It is the
# ref refs/live-run/lock, at a commit on main's tree whose message names the
# holder and whose committer date, set by GitHub, is when it was last taken or
# refreshed. Creating a ref that exists fails, so of two drivers starting
# together one wins. A PATCH is no compare-and-swap (a PATCH with force=false
# moved this ref to an unrelated commit, measured 2026-12-04), so an expired lock
# goes to the one driver that creates refs/live-run/took-<its sha>. A lock not
# refreshed for lock_ttl (two attempts' wall cap, each plus a minute, and ten
# minutes) has outlived any attempt, stranger-thread's two sessions included,
# and is expired.
lock_ref=live-run/lock lock_sha="" took_refs=""
lock_ttl=$(( 2 * (wall_cap + 60) + 600 ))
# <ref>: its sha, nothing where it is absent; returns 2 when the read fails.
ref_sha() {
  gh api "repos/$repo/git/matching-refs/$1" --jq ".[] | select(.ref == \"refs/$1\") | .object.sha" || return 2
}
lock_read() { ref_sha "$lock_ref"; }
# <ref> <sha>: create the ref, true when it is then at <sha>, a create whose
# answer was lost included (shell.md's create-then-verify).
ref_claim() {
  gh api "repos/$repo/git/refs" -f "ref=refs/$1" -f "sha=$2" >/dev/null 2>&1 || [ "$(ref_sha "$1")" = "$2" ]
}
# <sha>: the commit's committer date and message, tab-separated.
commit_of() { gh api "repos/$repo/git/commits/$1" --jq '[.committer.date, .message] | @tsv'; }
# <iso date>: true when it is older than lock_ttl.
expired() { [ $(( $(date +%s) - $(jq -rn --arg d "$1" '$d | fromdateiso8601') )) -gt "$lock_ttl" ]; }
# A new commit naming this driver, for the lock to point at.
lock_commit() {
  gh api "repos/$repo/git/commits" -f "message=live-run lock: ${tmp##*/} on $(hostname)" \
    -f "tree=$(git -C "$base" rev-parse 'origin/main^{tree}')" --jq .sha
}
# Take the lock, or exit unavailable: a fresh lock is another driver's run.
lock_take() {
  local c held info at who t old stale=""
  c=$(lock_commit) || unavailable "cannot write the fixture lock on $repo"
  if ref_claim "$lock_ref" "$c"; then lock_sha=$c; return; fi
  held=$(lock_read) && [ -n "$held" ] && info=$(commit_of "$held") || unavailable "cannot read the fixture lock on $repo"
  IFS=$'\t' read -r at who <<<"$info"
  expired "$at" || unavailable "the fixture is locked by $who, last refreshed $at"
  # A taker killed before its PATCH leaves its took- ref; once that ref's commit
  # has expired too, it is taken over the same way, by creating took-<its sha>.
  t=$held
  until ref_claim "live-run/took-$t" "$c"; do
    old=$(ref_sha "live-run/took-$t") && [ -n "$old" ] && info=$(commit_of "$old") \
      || unavailable "cannot read the takeover of the expired fixture lock"
    expired "${info%%$'\t'*}" || unavailable "another driver is taking over the expired fixture lock"
    stale+=" live-run/took-$t" t=$old
  done
  took_refs="$stale live-run/took-$t"
  # Re-read: a driver that read the same expired lock may have taken it over
  # and released it since, freeing the took- ref for this one.
  [ "$(lock_read)" = "$held" ] && gh api -X PATCH "repos/$repo/git/refs/$lock_ref" -f "sha=$c" -F force=true >/dev/null \
    || unavailable "cannot take over the expired fixture lock"
  lock_sha=$c
  echo "live-run: took over the fixture lock from $who, last refreshed $at" >&2
}
# Before each attempt: the lock still this driver's, its date moved to now.
lock_refresh() {
  local c
  [ "$(lock_read)" = "$lock_sha" ] || unavailable "the fixture lock is unread or no longer this driver's"
  c=$(lock_commit) && gh api -X PATCH "repos/$repo/git/refs/$lock_ref" -f "sha=$c" -F force=true >/dev/null \
    || unavailable "cannot refresh the fixture lock on $repo"
  lock_sha=$c
}
# On exit: delete the lock where it is still this driver's, and its took- refs.
# A failure is said on stderr; the lock then expires on its own.
lock_release() {
  local r
  for r in $took_refs; do
    gh api -X DELETE "repos/$repo/git/refs/$r" >/dev/null || echo "live-run: refs/$r not deleted" >&2
  done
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
