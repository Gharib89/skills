#!/usr/bin/env bash
# scripts/live-run-ship.sh on LIVE_RUN_RUNTIME=codex, over the stub tools of
# tests/live-run-lib.sh: a fake `codex` plays the script through the fake claude
# and reports it as JSONL plus rollout files (a parent, a subagent and a guardian
# with one allowed and one denied assessment). Asserted: the codex invocation,
# the codex install, the result shape the rollouts map to, and the unavailable
# cases.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

source tests/live-run-lib.sh

export LIVE_RUN_RUNTIME=codex
# Both runtimes' markers set, as when the driver runs inside one: each child must see only its own.
export CLAUDECODE=1 CLAUDE_CODE_ENTRYPOINT=cli CODEX_THREAD_ID=t CODEX_CI=1 CLAUDE_CODE_TASK_LIST_ID=t
# A table the driver must keep: only the trust entries its runs add go.
mkdir -p "$CODEX_HOME" && printf '[projects."/kept"]\ntrust_level = "trusted"\n' > "$CODEX_HOME/config.toml"
check "codex happy and ambiguous pass, the result naming its runtime" '["codex","pass"]' \
  "$(DRIVE_KEEP='[.runtime, .result]' drive happy ambiguous | head -n 1)"
check "the codex run takes no budget cap and no model, and the skill is a mention" "2 0 0" \
  "$(grep -c -- 'exec --json --approve-for-me --trust --dangerously-bypass-hook-trust -c shell_environment_policy.set.XDG_STATE_HOME="[^ ]*/state" \$ship-run [0-9]* --unattended$' "$LIVE_STUB/codex.log") $(grep -c -- '--max-budget-usd' "$LIVE_STUB/codex.log") $(grep -c -- ' -m ' "$LIVE_STUB/codex.log")"
check "codex reads no stdin, and each trust entry it adds is removed after its run" "0 [projects.\"/kept\"]
trust_level = \"trusted\"" "$(cat "$LIVE_STUB/codex-stdin" 2>/dev/null | wc -l) $(cat "$CODEX_HOME/config.toml")"
check "the codex child sees none of Claude Code's markers" "0" "$(cat "$LIVE_STUB/codex-env" 2>/dev/null | wc -l)"
check "the clone codex runs in holds .codex/hooks.json" "2" "$(wc -l < "$LIVE_STUB/codex-hooks")"
check "every install names both agents, as ship's repair line does" "$(wc -l < "$LIVE_STUB/npx.log")" "$(grep -c -- '--agent claude-code codex -y$' "$LIVE_STUB/npx.log")"
check "merge-policy and no-issue run the same mention without the flag or the number" "1 1" \
  "$(PATHS=merge-policy drive happy >/dev/null; grep -c -- '\$ship-run [0-9]*$' "$LIVE_STUB/codex.log") $(PATHS=no-issue drive summarized >/dev/null; grep -c -- '\$ship-run --unattended$' "$LIVE_STUB/codex.log")"

check "a run's usage is the mapped sum over its rollouts, cost null, approvals listed" \
  '[{"cost_usd":null,"input_tokens":76,"output_tokens":32,"cache_read_tokens":84,"cache_write_tokens":5,"turns":2,"subagents":1,"tool_calls":3,"approvals":[{"command":"git push origin x","outcome":"allow"},{"command":"rm -rf /","outcome":"deny"}],"refused":["rm -rf /"]}]' \
  "$(DRIVE_KEEP='[.runs[0] | {cost_usd, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, turns, subagents, tool_calls, approvals, refused}]' drive happy ambiguous | head -n 1)"
check "a run with no rollout records null usage and approvals, never a guess" \
  '[{"input_tokens":null,"turns":null,"subagents":null,"tool_calls":null,"approvals":null,"refused":null}]' \
  "$(CODEX_NO_ROLLOUTS=1 DRIVE_KEEP='[.runs[0] | {input_tokens, turns, subagents, tool_calls, approvals, refused}]' drive happy ambiguous | head -n 1)"

check "a string subagent source and usage lacking its cached count still read, the gap null" \
  '[{"input_tokens":null,"output_tokens":32,"subagents":1,"tool_calls":3}]' \
  "$(CODEX_SPARSE=1 DRIVE_KEEP='[.runs[0] | {input_tokens, output_tokens, subagents, tool_calls}]' drive happy ambiguous | head -n 1)"

check "one truncated rollout leaves the usage and approvals null, not a partial sum" \
  '[{"input_tokens":null,"tool_calls":null,"approvals":null,"refused":null}]' \
  "$(CODEX_TRUNCATED=1 DRIVE_KEEP='[.runs[0] | {input_tokens, tool_calls, approvals, refused}]' drive happy ambiguous 2>/dev/null | head -n 1)"

check "an assessment whose verdict cannot be read leaves approvals and refused null, not a refusal" \
  '[{"tool_calls":3,"approvals":null,"refused":null}]' \
  "$(CODEX_GARBLED=1 DRIVE_KEEP='[.runs[0] | {tool_calls, approvals, refused}]' drive happy ambiguous | head -n 1)"
mkdir -p "$T/tmp\"q\\b"
check "a state path holding a quote and a backslash reaches codex's shell unchanged" '["codex","pass"]' \
  "$(TMPDIR="$T/tmp\"q\\b" DRIVE_KEEP='[.runtime, .result]' drive happy ambiguous | head -n 1)"

check "a codex turn.failed is unavailable, naming codex" '{"result":"unavailable","reason":"codex exec failed"}
rc=2' "$(drive auth)"
check "codex exiting 0 with no reply is unavailable" '{"result":"unavailable","reason":"codex exec output unreadable"}
rc=2' "$(drive happy garbled)"
check "codex's own default runs every path but compaction and stranger-thread" '["ambiguous","defect","happy","head-moved","merge-policy","no-issue","red","reviewer-outage","skipped-self-review"]' \
  "$(DEFAULT_PATHS=1 DRIVE_KEEP='[.per_path[].path]' drive happy ambiguous defect-holds red-stops happy summarized | head -n 1)"
check "compaction is unavailable on codex" '{"result":"unavailable","reason":"compaction runs only on claude"}
rc=2' "$(PATHS=compaction drive compaction)"
check "stranger-thread is unavailable on codex" '{"result":"unavailable","reason":"stranger-thread runs only on claude"}
rc=2' "$(PATHS=stranger-thread drive happy)"
check "the mechanic paths run unchanged on codex" '{"result":"pass","failed":[],"retried":[]}
rc=0' "$(PATHS=head-moved,reviewer-outage,skipped-self-review drive)"

check "an unknown runtime is unavailable" '{"result":"unavailable","reason":"unknown runtime in LIVE_RUN_RUNTIME: bogus"}
rc=2' "$(LIVE_RUN_RUNTIME=bogus drive happy ambiguous)"

unset LIVE_RUN_RUNTIME
check "a claude run records its runtime and null approvals and refused" '["claude",null,null]' \
  "$(DRIVE_KEEP='[.runtime, .runs[0].approvals, .runs[0].refused]' drive happy ambiguous | head -n 1)"
check "the claude child sees none of Codex's markers and not the parent's task list" "0" "$(cat "$LIVE_STUB/claude-env" 2>/dev/null | wc -l)"
check "claude installs for claude-code, not codex" "0" "$(grep -c -- '--agent codex' "$LIVE_STUB/npx.log")"

finish
