#!/usr/bin/env bash
# The fake `codex` of tests/live-run-lib.sh, written into its $T/bin. Sourced by
# tests/live-run-lib.sh, never run.
cat > "$T/bin/codex" <<'CODEX'
#!/usr/bin/env bash
# `codex exec ... "<prompt>"`: logs its arguments, plays the prompt (its leading
# `$ship-run` read as `/ship-run`) through the stub claude for the next line of
# the script, and reports that session as Codex does: JSONL on stdout, and
# rollout files under $CODEX_HOME/sessions of a parent, a subagent and a guardian
# with two assessments, one allowed and one denied. A session claude fails is a
# turn.failed and exit 1. CODEX_NO_ROLLOUTS=1 writes no rollout.
S=$LIVE_STUB
printf '%s\n' "$*" >> "$S/codex.log"
[ ! -f .codex/hooks.json ] || echo hooks >> "$S/codex-hooks"
[ -z "${CLAUDECODE:-}${CLAUDE_CODE_ENTRYPOINT:-}${CLAUDE_CODE_REMOTE:-}" ] || echo leaked >> "$S/codex-env"
[ "$(readlink /proc/self/fd/0)" = /dev/null ] || echo stdin >> "$S/codex-stdin"
# --trust records the folder in config.toml, as Codex does.
[[ " $* " != *" --trust "* ]] || { mkdir -p "$CODEX_HOME" && printf '[projects."%s"]\ntrust_level = "trusted"\n\n' "$(pwd -P)" >> "$CODEX_HOME/config.toml"; }
# The sandboxed shell sees XDG_STATE_HOME only through shell_environment_policy, as Codex's does.
# The value is a TOML basic string, read back here as the JSON string it also is.
state=$(printf '%s\n' "$@" | sed -n 's/^shell_environment_policy\.set\.XDG_STATE_HOME=//p' | jq -Rr 'fromjson? // empty')
if [ -n "$state" ]; then export XDG_STATE_HOME=$state; else export XDG_STATE_HOME=$S/sandbox-read-only; fi
prompt=${*: -1}; prompt=${prompt/#\$ship-run//ship-run}
out=$(claude -p "$prompt"); rc=$?
if [ "$rc" -ne 0 ]; then
  jq -cn '{type: "turn.failed", error: {message: "credits exhausted"}}'; exit 1
fi
tid=thread-$(date +%s%N)
jq -cn --arg t "$tid" '{type: "thread.started", thread_id: $t}'
jq -cn '{type: "item.completed", item: {type: "error", message: "a warning"}}'
if reply=$(jq -er '.result | strings' <<<"$out" 2>/dev/null); then
  jq -cn --arg r "$reply" '{type: "item.completed", item: {type: "agent_message", text: $r}}'
fi
jq -cn '{type: "turn.completed", usage: {}}'
[ -z "${CODEX_NO_ROLLOUTS:-}" ] || exit 0
d=$CODEX_HOME/sessions/2026/12/04; mkdir -p "$d"
meta() { # <id> <source json> <thread_source>
  jq -cn --arg i "$1" --arg t "$tid" --argjson s "$2" --arg ts "$3" \
    '{type: "session_meta", payload: {id: $i, session_id: $t, parent_thread_id: null, source: $s, thread_source: $ts}}'
}
rec() { jq -cn '{type: "token_usage_record", payload: {model: "gpt-x"}}'; }
usage() { # <input> <cached> <write> <output>
  jq -cn --argjson a "$1" --argjson b "$2" --argjson c "$3" --argjson o "$4" \
    '{type: "event_msg", payload: {type: "token_count", info: {total_token_usage: {input_tokens: $a, cached_input_tokens: $b,
      cache_write_input_tokens: $c, output_tokens: $o, reasoning_output_tokens: 0, total_tokens: ($a + $o)}}}}'
}
call() { jq -cn --arg k "$1" '{type: "response_item", payload: {type: $k}}'; }
# CODEX_SPARSE=1: the subagent's source names it by a string, and the parent's
# last usage lacks cached_input_tokens, shapes the driver must read, not drop.
if [ -n "${CODEX_SPARSE:-}" ]; then sub_src='{"subagent": "review"}'; else sub_src='{"subagent": {"thread_spawn": {}}}'; fi
last_usage() { if [ -n "${CODEX_SPARSE:-}" ]; then jq -cn '{type: "event_msg", payload: {type: "token_count", info: {total_token_usage: {input_tokens: 100, output_tokens: 20}}}}'; else usage 100 60 5 20; fi; }
{ meta "$tid" '"exec"' user; rec; usage 1 0 0 1; rec; call custom_tool_call; last_usage; } \
  > "$d/rollout-2026-12-04T00-00-00-$tid.jsonl"
{ meta "$tid-sub" "$sub_src" user; rec; call function_call; call function_call; usage 10 4 0 5; } \
  > "$d/rollout-2026-12-04T00-00-01-$tid-sub.jsonl"
ask() { # <command> <outcome>
  jq -cn --arg c "$1" '{type: "response_item", payload: {type: "message", role: "user", content: [
    {type: "input_text", text: "context"}, {type: "input_text", text: "Planned action JSON:\n"},
    {type: "input_text", text: ({command: ["/usr/bin/zsh", "-lc", $c], cwd: "/x", sandbox_permissions: "require_escalated"} | tojson)}]}}'
  jq -cn --arg o "$2" '{type: "response_item", payload: {type: "message", role: "assistant", content: [
    {type: "output_text", text: (if $o == "garbled" then "not json" else ({risk_level: "low", outcome: $o, rationale: "r"} | tojson) end)}]}}'
}
{ meta "$tid-g" '{"subagent": {"other": "guardian"}}' guardian_review; rec; ask 'git push origin x' allow; ask 'rm -rf /' "$(if [ -n "${CODEX_GARBLED:-}" ]; then echo garbled; else echo deny; fi)"; usage 50 20 0 7
  # CODEX_GARBLED=1: the denied assessment's reply is not JSON.
  # CODEX_TRUNCATED=1: the guardian rollout ends mid-line, as a killed session leaves it.
  [ -z "${CODEX_TRUNCATED:-}" ] || printf '{"type": "event_msg", "payload": {"ty'; } \
  > "$d/rollout-2026-12-04T00-00-02-$tid-g.jsonl"
CODEX
