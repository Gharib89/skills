#!/usr/bin/env bash
# The 3-day owner-run reminder (#1570) wakes the watcher: on a ledger with no
# linked-machine entry, an owner-run ticket or task that has been the owner's for 3 days
# and was not reminded ends the watch with `owner-run-due`, carrying a reconcile
# summary with the one `owner-run` row; the reconcile stamps `owner_run_reminded`, so a
# fresh watch times out; an entry under 3 days wakes nothing. The clock is pinned
# through SA_NOW. Fake `t3` and `gh` are on PATH.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake"
export PATH="$tmp/bin:$PATH" SA_FAKE=$tmp/fake XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
led=$tmp/ledger.json
repo=acme/widgets
t0=1795000000 # 2026-11-18T11:06:40Z
since='2026-11-15T11:06:40Z' # exactly 3 days before t0
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }
R() { SA_NOW=$1 bash "$s/reconcile.sh" --ledger "$led" >/dev/null; }
W() { SA_NOW=$1 bash "$s/watch.sh" --ledger "$led" --interval 1 --recheck 0 --timeout 2 | sed -n 1p; }
ev() { jq -r '"\(.key // "null") \(.event)"'; }
rows() { jq -c '[.summary.escalate[] | select(.reason == "owner-run") | .key]'; }

L add --repo $repo --number 1 --thread th-1 --worktree /wt/1 --branch feat/x-1 >/dev/null
sa_thread th-1 idle 1 0 /wt/1 feat/x-1; sa_pr $repo feat/x-1 none; sa_issue $repo 1 open
L add --task review --thread th-t --worktree /wt/t --branch feat/t >/dev/null
sa_thread th-t idle 1 0 /wt/t feat/t
R $t0
L take $repo#1 >/dev/null
L take task:review >/dev/null

# --- under 3 days: nothing wakes ----------------------------------------------------------------
L set $repo#1 owner_run_since '"2026-11-15T11:06:41Z"' >/dev/null
L set task:review owner_run_since '"2026-11-15T11:06:41Z"' >/dev/null
check "owner-run for just under 3 days: the watcher times out" "null timeout" "$(W $t0 | ev)"
L set task:review owner_run_since '"2026-11-17T00:00:00Z"' >/dev/null

# --- due, ticket: the wake carries the one owner-run row, and the reminder is stamped ------------
L set $repo#1 owner_run_since "\"$since\"" >/dev/null
out=$(W $t0)
check "an owner-run ticket at 3 days wakes the watcher with owner-run-due" "$repo#1 owner-run-due" "$(ev <<<"$out")"
check "its summary lists the one owner-run row, for that key" "[\"$repo#1\"]" "$(rows <<<"$out")"
check "the entry is stamped reminded" true "$(L get $repo#1 | jq -r .owner_run_reminded)"
check "a fresh watch on the same ledger times out: no second wake" "null timeout" "$(W $((t0 + 60)) | ev)"

# --- due, task ------------------------------------------------------------------------------------
L set task:review owner_run_since "\"$since\"" >/dev/null
out=$(W $t0)
check "an owner-run task at 3 days wakes it too" "task:review owner-run-due" "$(ev <<<"$out")"
check "with its own owner-run row" '["task:review"]' "$(rows <<<"$out")"
check "and after that reconcile a fresh watch times out" "null timeout" "$(W $((t0 + 60)) | ev)"

finish
