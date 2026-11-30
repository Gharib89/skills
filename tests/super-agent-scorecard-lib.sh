# Shared by super-agent's `scorecard row` tests (super-agent-scorecard.test.sh and
# super-agent-scorecard-backfill.test.sh), sourced after tests/lib.sh and
# super-agent-launch-lib.sh: the paths, the `row` call and the transcript line builders.
# shellcheck disable=SC2034,SC2154  # day, dir, card and long are read by the tests; tmp, s and led come from the libs
export HOME=$tmp/home CLAUDE_CONFIG_DIR='' T3CODE_THREAD_ID=''
sc=$s/scorecard.sh
day=2026-11-19
dir=$(dirname "$led")
card=$dir/scorecard.jsonl
R() { bash "$sc" row --ledger "$led" "$@"; }

# --- transcript fixture: one JSON line per entry, built by hand --------------
u() { jq -cn --arg ts "$1" --arg t "$2" '{type: "user", timestamp: $ts, message: {role: "user", content: $t}}'; }
result() { jq -cn --arg ts "$1" '{type: "user", timestamp: $ts, message: {role: "user", content: [{type: "tool_result", content: "ok"}]}}'; }
# a <ts> <message id> <usage json> <content json>
a() { jq -cn --arg ts "$1" --arg id "$2" --argjson us "$3" --argjson c "$4" \
  '{type: "assistant", timestamp: $ts, message: {id: $id, model: "claude-x", usage: $us, content: $c}}'; }
txt() { jq -cn --arg t "$1" '{type: "text", text: $t}'; }
bash_call() { jq -cn --arg c "$1" --arg id "${2:-x}" --argjson bg "${3:-false}" \
  '{type: "tool_use", name: "Bash", id: $id, input: {command: $c, run_in_background: $bg}}'; }
use() { jq -cn --argjson i "$1" --argjson cr "$2" --argjson o "$3" \
  '{input_tokens: $i, cache_creation_input_tokens: 0, cache_read_input_tokens: $cr, output_tokens: $o}'; }
long=$(printf "%01600d" 0)
