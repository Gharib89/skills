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
# refreshed for its holder's lock_ttl (two attempts' wall cap, each plus a
# minute, and ten minutes) has outlived any attempt, stranger-thread's two
# sessions included, and is expired. The commit message records that ttl, since
# a driver with a shorter wall cap would expire a holder still running.
lock_ref=live-run/lock lock_sha="" took_refs=()
lock_ttl=$(( 2 * (wall_cap + 60) + 600 ))
# <ref>: its sha, nothing where it is absent; returns 2 when the read fails.
ref_sha() {
  gh api "repos/$repo/git/matching-refs/$1" --jq ".[] | select(.ref == \"refs/$1\") | .object.sha" || return 2
}
lock_read() { ref_sha "$lock_ref"; }
# <ref> <sha>: post the create once; its answer is not read, since one can be
# lost after the ref lands. The ref read back says who holds it
# (shell.md's create-then-verify).
ref_create() { gh api "repos/$repo/git/refs" -f "ref=refs/$1" -f "sha=$2" >/dev/null 2>&1 || :; }
# <sha>: the commit's committer date and message, tab-separated.
commit_of() { gh api "repos/$repo/git/commits/$1" --jq '[.committer.date, .message] | @tsv'; }
# <iso date> <message> <reason while fresh> <reason when unparsable>: return
# when the date is older than the ttl the message records, else exit
# unavailable with the reason that applies.
expired_or() {
  local s ttl=${2##*, ttl }
  ttl=${ttl% s}
  [[ $ttl =~ ^[0-9]+$ ]] || unavailable "$4"
  s=$(jq -rn --arg d "$1" '$d | fromdateiso8601' 2>/dev/null) && [ -n "$s" ] || unavailable "$4"
  [ $(( $(date +%s) - s )) -gt "$ttl" ] || unavailable "$3"
}
# A new commit naming this driver, for the lock to point at.
lock_commit() {
  gh api "repos/$repo/git/commits" -f "message=live-run lock: $run_id on $(hostname), ttl $lock_ttl s" \
    -f "tree=$(git -C "$base" rev-parse 'origin/main^{tree}')" --jq .sha
}
# Take the lock, or exit unavailable: a fresh lock is another driver's run.
lock_take() {
  local mine held info at who taken taker stale=()
  mine=$(lock_commit) || unavailable "cannot write the fixture lock on $repo"
  ref_create "$lock_ref" "$mine"
  held=$(lock_read) && [ -n "$held" ] || unavailable "cannot read the fixture lock on $repo"
  [ "$held" != "$mine" ] || { lock_sha=$mine; return; }
  info=$(commit_of "$held") || unavailable "cannot read the fixture lock on $repo"
  IFS=$'\t' read -r at who <<<"$info"
  expired_or "$at" "$who" "the fixture is locked by $who, last refreshed $at" "cannot read the fixture lock's date or ttl on $repo"
  # A taker killed before its PATCH leaves its took- ref; once that ref's commit
  # has expired too, it is taken over the same way, by creating took-<its sha>.
  taken=$held
  while :; do
    ref_create "live-run/took-$taken" "$mine"
    taker=$(ref_sha "live-run/took-$taken") || unavailable "cannot read the takeover of the expired fixture lock"
    [ "$taker" != "$mine" ] || break
    # Gone since the create failed: the other taker released it, and the lock
    # it took is no longer the expired one read above.
    [ -n "$taker" ] || unavailable "another driver took over the expired fixture lock"
    info=$(commit_of "$taker") || unavailable "cannot read the takeover of the expired fixture lock"
    expired_or "${info%%$'\t'*}" "${info#*$'\t'}" "another driver is taking over the expired fixture lock" "cannot read the takeover's date or ttl on $repo"
    stale+=("live-run/took-$taken") taken=$taker
  done
  took_refs=("${stale[@]}" "live-run/took-$taken")
  # Re-read: a driver that read the same expired lock may have taken it over
  # and released it since, freeing the took- ref for this one.
  [ "$(lock_read)" = "$held" ] && gh api -X PATCH "repos/$repo/git/refs/$lock_ref" -f "sha=$mine" -F force=true >/dev/null \
    || unavailable "cannot take over the expired fixture lock"
  lock_sha=$mine
  echo "live-run: took over the fixture lock from $who, last refreshed $at" >&2
}
# Before each attempt, by the parent alone (pool.sh's launch): the lock still
# this driver's, its date moved to now. Every running attempt started at or
# before the last refresh, so the ttl, longer than any attempt, covers them all.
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
  for r in "${took_refs[@]}"; do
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
# select before the driver's; returns 2 when a read fails. The list lags a close
# (a swept issue was still listed open, measured 2026-12-04), so each listed
# issue is read again on its own.
ready_issues() {
  local n listed
  listed=$(gh api --paginate "repos/$repo/issues?state=open&labels=ready-for-agent&per_page=100" \
    --jq '.[] | select(.pull_request == null) | .number') || return 2
  for n in $listed; do
    gh api "repos/$repo/issues/$n" \
      --jq 'select(.state == "open" and .assignees == [] and any(.labels[]; .name == "ready-for-agent")) | .number' || return 2
  done
}
