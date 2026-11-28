#!/usr/bin/env bash
# Replay: the 18 Nov audit recorded five merges the pinned super-agent thread made
# itself, past ship's merge gate (issue #1389, decision #1354). Only the skill's prose
# ("its owner skill merges") stood in the way. The incident version is the scripts at
# 24dc43ba (18 Nov), whose call guard judges only sends and lets every merge through.
# Only an exit 2 blocks a PreToolUse call, so the merge runs unless the hook exited 2.
# Fixed: the call guard refuses a merge in each form the pinned thread can make it
# (`gh pr merge`, a `gh api` call on a pull's `/merge`, ship's `merge.sh`, the T3
# merge tool) and logs `{event: "refused", reason: "merge"}`; a read of the PR passes.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
led=$tmp/ledger.json log=$tmp/call-guard.jsonl
bash_call() { jq -cn --arg c "$1" '{hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: {command: $c}}'; }
G() { bash "$s/call-guard.sh" --ledger "$led" <<<"$1" >/dev/null 2>&1; }

merges=(
  "gh pr merge 5 --squash --repo acme/widgets"
  "cd /x && gh pr merge 5"
  "gh api -X PUT repos/acme/widgets/pulls/5/merge -f merge_method=squash"
  "gh api repos/acme/widgets/pulls/5/merge --method PUT"
  "bash /home/o/.claude/skills/ship-run/scripts/merge.sh 5 1389"
  ".claude/skills/ship-run/scripts/merge.sh 5"
  "gh -R acme/widgets pr merge 5"
  "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'"
  "source .claude/skills/ship-run/scripts/merge.sh"
  ". ./scripts/merge.sh 5" "true; . merge.sh 5"
  'bash -c "gh pr merge 5"' "sh -c 'gh pr merge 5'" 'eval "gh pr merge 5"' 'x="$(gh pr merge 5)"'
)
for c in "${merges[@]}"; do
  rm -f "$log"
  G "$(bash_call "$c")"; rc=$?
  check_rc "a merge call ($c) is refused, exit 2" 2 "$rc"
  check "and logged by reason" "refused merge" "$(jq -r '"\(.event) \(.reason)"' "$log" 2>/dev/null)"
done
rm -f "$log"
G '{"hook_event_name":"PreToolUse","tool_name":"mcp__t3-code__pull_request_merge","tool_input":{"number":5}}'; rc=$?
check_rc "the T3 merge tool is refused, exit 2" 2 "$rc"
check "and logged by reason" "refused merge mcp__t3-code__pull_request_merge" "$(jq -r '"\(.event) \(.reason) \(.tool)"' "$log" 2>/dev/null)"

rm -f "$log"
# Reads, and near misses: a merge named inside quotes, another script ending in merge.sh,
# merge.sh asked for its help, a git merge, a quoted mutation name, a single-quoted
# command substitution, a `.` that is no command, a wrapper named inside a message, an
# escaped `\$(`, a GET of the merge status, a wrapper word passed as an argument.
for c in "gh pr view 5 --json mergeable" "gh api repos/acme/widgets/pulls/5" "grep -n merge.sh notes.md" "gh pr checks 5" \
  'echo "gh pr merge 5"' 'git commit -m "refuse gh pr merge"' "rg 'gh pr merge' docs" "bash premerge.sh" \
  "./scripts/automerge.sh 5" "bash merge.sh --help" "git merge origin/main" \
  'git log --grep "gh api graphql mergePullRequest"' "git commit -m 'x \$(gh pr merge 5)'" "find . merge.sh" \
  "git commit -m \"fix: bash -c 'gh pr merge 5' is refused\"" "git log --grep 'bash -c \"gh pr merge 5\"'" \
  'grep -n "\$(gh pr merge 5)" f' "gh api repos/acme/widgets/pulls/5/merge" "echo bash merge.sh" \
  "printf %s source merge.sh"; do
  G "$(bash_call "$c")"; rc=$?
  check_rc "a read or near miss ($c) passes" 0 "$rc"
done
check "and nothing is logged" none "$([ -f "$log" ] && echo logged || echo none)"
check "the generated call guard entry matches the T3 merge tool" 1 \
  "$(bash -c 'source "$1/_lib.sh"; sa_call_guard_entry' _ "$PWD/$s" | jq -r .matcher | tr '|' '\n' | grep -cx 'mcp__t3-code__pull_request_merge')"

finish
