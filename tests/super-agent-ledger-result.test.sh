#!/usr/bin/env bash
# super-agent's `ledger add --task <slug> --result <text>`: a headless entry, the record of a
# job that ran in this session's own process and settled when its script exited (a second
# view, #1393). It has no thread and no worktree, is `settled` at once with its result, and
# `status` prints it once under Finished. Driven through the command lines.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
export XDG_CONFIG_HOME=$tmp/config
trap 'rm -rf "$tmp"' EXIT
led=$tmp/ledger.json
# present whatever the real clock reads: off hours would hold the block (posture.json beside the ledger)
printf '{"present_until": 9999999999}\n' > "$tmp/posture.json"
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }

out=$(L add --task second-view-1 --result "Second view on acme/widgets#4: 9 points https://github.com/acme/widgets/issues/4#issuecomment-1" \
  --repo acme/widgets --instance claude --model claude-opus-5-5 --job design --routed route); rc=$?
check_rc "a headless entry exits 0" 0 "$rc"
check "its key is the task's" task:second-view-1 "$(jq -r .key <<<"$out")"
e=$(L get task:second-view-1)
check "it has no thread and no worktree" "null null" "$(jq -r '"\(.thread) \(.worktree)"' <<<"$e")"
check "it is settled at once, headless, with its result" "task settled true Second view on acme/widgets#4: 9 points https://github.com/acme/widgets/issues/4#issuecomment-1" \
  "$(jq -r '"\(.kind) \(.stage) \(.headless) \(.result)"' <<<"$e")"
check "it carries settled_at and no cleanup owed" "true false" "$(jq -r '"\(.settled_at != null) \(has("cleanup_owed"))"' <<<"$e")"
check "and the route's instance, model, job and routed" "claude claude-opus-5-5 design route" "$(jq -r '"\(.instance_id) \(.model) \(.job) \(.routed)"' <<<"$e")"
check "reconcile-visible counts: it is not open" 0 "$(L list --open | jq '.entries | length')"
status() { bash "$s/status.sh" --ledger "$led"; }
check "status prints it once under Finished" 1 "$(status | jq -r .block | grep -c '^Finished (1): task:second-view-1: Second view on acme/widgets#4')"
check "and not on the next block" "" "$(status | jq -r .block | grep '^Finished')"
check "a headless entry can take the key again after a drop" task:second-view-1 "$(L drop task:second-view-1 >/dev/null; L add --task second-view-1 --result r | jq -r .key)"

refused() { # <case> <args>...: exits 2 and leaves no entry
  local c=$1; shift
  L add --task t-x "$@" >/dev/null 2>&1; check_rc "$c exits 2" 2 "$?"
  check "$c leaves no entry" "" "$(L list | jq -r '.entries[] | select(.key == "task:t-x") | .key')"
}
refused "--result with --thread" --result r --thread th
refused "--result with --launching" --result r --launching
refused "--result with --interactive" --result r --interactive
refused "--result with --worktree" --result r --worktree /w
check_rc "--result with no --task exits 2" 2 "$(L add --repo a/b --number 1 --branch b --worktree /w --result r >/dev/null 2>&1; echo $?)"
check_rc "--result on adopt exits 2" 2 "$(L adopt --task t-y --thread th --result r >/dev/null 2>&1; echo $?)"

finish
