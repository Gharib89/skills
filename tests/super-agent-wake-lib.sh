#!/usr/bin/env bash
# Fixtures for the wake command's tests. Source it after tests/super-agent-launch-lib.sh,
# whose bare PATH, fleet, ledger, quota and `issue` helper it builds on: it adds
# `setsid`, `git`, `sleep`, `pkill` and `ln` to that PATH, and the helpers below.
# shellcheck disable=SC2034 # wt is read by the sourcing test
# shellcheck disable=SC2154 # tmp, s, led and the sa_* helpers come from the libraries before it
for t in setsid git sleep pkill ln; do
  p=$(PATH=/usr/local/bin:/usr/bin:/bin; command -v "$t") && (PATH=/usr/local/bin:/usr/bin:/bin; ln -s "$p" "$tmp/tools/$t") || exit 2
done
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
wt=$tmp/repo/wt-3

# watcher_runs: yes when the ledger's lock names a live watch.sh
watcher_runs() {
  local p args
  p=$(cat "$led.watch" 2>/dev/null)
  args=$([ -n "$p" ] && /bin/ps -p "$p" -o args= 2>/dev/null)
  grep -q 'watch\.sh' <<<"$args" && echo yes || echo no
}
# wake_cmd [flag]...: the wake command on the fixture, its wake id pinned (SA_WAKE_ID) and
# the saved quota read stamped with it, so its refresh reprints the read the case set
wake_cmd() {
  jq -c '.wake = "wake-t"' "$quota" > "$tmp/quota.tmp" && mv "$tmp/quota.tmp" "$quota" || return 2
  SA_WAKE_ID=t bash "$s/wake.sh" --ledger "$led" --fleet "$fleet" --quota "$quota" --machine home "$@"
}
# with_project <thread id> <project id>: the thread as `t3 thread show` answers it, in that project
with_project() {
  jq -c --arg p "$2" '.thread.projectId = $p' "$SA_FAKE/threads/$1.json" > "$tmp/thread.json" \
    && mv "$tmp/thread.json" "$SA_FAKE/threads/$1.json"
}
# wake_fixture: ticket 3 merged and settled, its clean pushed worktree owed its cleanup and
# its criteria checked; ticket 9 a ready waiting row; the super agent's own thread
wake_fixture() {
  rm -rf "$tmp/repo"; mkdir -p "$tmp/repo"; sa_worktree_repo "$tmp/repo"
  git -C "$tmp/repo/main" worktree add -q "$wt" -b feat/old-3 main 2>/dev/null
  git -C "$wt" push -q origin feat/old-3 2>/dev/null
  bash "$s/ledger.sh" --ledger "$led" add --repo acme/widgets --number 3 --thread t-3 \
    --worktree "$wt" --branch feat/old-3 >/dev/null
  sa_stage "$led" acme/widgets#3 settled
  bash "$s/ledger.sh" --ledger "$led" set acme/widgets#3 cleanup_owed true >/dev/null
  bash "$s/ledger.sh" --ledger "$led" set acme/widgets#3 observed \
    '{"status":"idle","run_count":1,"pending":0,"pr":{"number":7,"state":"merged"}}' >/dev/null
  sa_thread t-3 idle 1 0 "$wt" feat/old-3; with_project t-3 p-widgets
  bash "$s/ledger.sh" --ledger "$led" self th-super >/dev/null
  sa_thread th-super running 1 0 '' ''
  issue 9 "widgets: add a gadget" ready-for-agent S
  bash "$s/ledger.sh" --ledger "$led" wait acme/widgets#9 --reason queued --area src/gadget >/dev/null
  sa_pr acme/widgets feat/add-a-gadget-9 none; sa_pr acme/widgets feat/old-3 merged
}
