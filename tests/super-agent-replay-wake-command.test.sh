#!/usr/bin/env bash
# Replay: a routine wake with nothing to judge still cost the pinned thread 4 to 6
# calls over its whole context, because reconcile only printed the wake's
# actions and the model carried each out by hand: 7% of spend was wakes that only
# cleaned up and wrote the ledger and 13% wakes that only launched (the counts of
# #1367, 6 to 23 Nov; decision #1368, issue #1399). The incident version is the
# scripts at ec77ede9, which have no wake command. The fixture is hand-built
# through tests/super-agent-fake.sh and tests/super-agent-launch-lib.sh: one merged
# entry whose clean worktree is owed its cleanup, one ready waiting row, and the
# super agent's own thread. Fixed: one wake command removes the worktree, launches
# the row through the fake `t3`, leaves the watcher running and prints one text,
# with no model in the loop.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
source tests/super-agent-wake-lib.sh

reset
wake_fixture
out=$(wake_cmd 2>"$tmp/err"); rc=$?
check_rc "the wake command exits 0" 0 "$rc"
check "the merged entry's worktree is removed" no "$([ -d "$wt" ] && echo yes || echo no)"
check "and its cleanup is no longer owed" false "$(jq '.entries["acme/widgets#3"].cleanup_owed' "$led")"
check "the ready row is launched through t3 thread start, in the repo's project" 1 \
  "$(grep -c '^t3 thread start p-widgets - ' "$SA_FAKE/calls")"
check "and recorded on the thread it started" th-new-1 "$(jq -r '.entries["acme/widgets#9"].thread' "$led")"
check "on the model and effort its size's row names, none passed by hand" "claude-sonnet-5-6 medium" \
  "$(jq -r '.entries["acme/widgets#9"] | "\(.model) \(.effort)"' "$led")"
check "the watcher is running when the command returns" yes "$(watcher_runs)"
check "the answer is one JSON line, then the text" 1 "$(sed -n 1p <<<"$out" | jq -s length)"
check "the text after it is one changed block naming the launch, no second answer" "1 0" \
  "$(sed 1d <<<"$out" | grep -c 'widgets#9') $(sed 1d <<<"$out" | grep -c '^{')"
check "nothing is left for the model" "[] [] []" \
  "$(jq -c '[.summary.cleanup, .summary.escalate, .summary.ready] | map(tojson) | join(" ")' -r <<<"$(sed -n 1p <<<"$out")")"

finish
