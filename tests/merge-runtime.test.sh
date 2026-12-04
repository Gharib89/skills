#!/usr/bin/env bash
# merge by agent runtime over the Host fake (#1510): a Codex run stops at the
# merge gate, so with Codex's markers alone even an admitted head is refused
# `codex-runtime` with nothing merged, and Claude Code's marker merges the same
# admission as before.
# Turn check: names merge.sh, run-file.sh and _lib.sh, whose fixture lives in tests/merge-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/merge-lib.sh

codex() { ( cd "$repo" && env -u CLAUDECODE -u CLAUDE_CODE_REMOTE CODEX_THREAD_ID=t bash "$mech" "$@" --run t ); }
reset; push_at "$A"; pr 1 open "$A"
out=$(codex 7 none "$A" 2>/dev/null); rc=$?
check_rc "a Codex run is refused at the merge" 1 "$rc"
check "the refusal names the runtime" "codex-runtime: " "$(jq -r .error <<<"$out" | cut -c1-15)"
check "and hands the merge to a human or a Claude Code session" true \
  "$(grep -q 'Claude Code session' <<<"$(jq -r .remedy <<<"$out")" && echo true)"
no_merge "a Codex run"

reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
(cd "$repo" && env -u CODEX_THREAD_ID -u CODEX_CI CLAUDECODE=1 bash "$mech" 7 none "$A" --run t) >/dev/null 2>&1; rc=$?
check_rc "a Claude Code run merges on the same admission" 0 "$rc"

finish
