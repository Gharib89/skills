#!/usr/bin/env bash
# The compact guard: a Stop hook that tells the pinned thread to compact at a
# wake's end once its context passes 300k tokens. The context is the last real
# call's input, cache write and cache read in the transcript the hook input
# names (`transcript_path`). Over the point it blocks the stop once with the
# `compact_now` call to make, carrying the instruction that holds the summary to
# what the ledger does not (the owner's unanswered asks and rulings not yet
# recorded) and the line that resumes the loop; the stop after that (`stop_hook_active`
# true) passes. Under the point it says nothing.
#
# A stop whose turn already queued a compaction is allowed and logged `queued`: a
# second `compact_now` would cost calls over the point and replace the first one's
# instructions. Queued means the transcript's tail holds the plugin's acceptance of
# a `compact_now` call under this turn's `promptId`, which Claude Code writes on
# every user entry of a turn. An earlier turn's does not count: a queued compaction
# can be dropped when another message arrives first. A refused call, or an entry it
# cannot read, blocks as if there were none.
#
# 300k is the owner's choice: a lower point compacted the thread too often. The
# smart-compact plugin asks for a compaction at 80% of the auto-compact point,
# which follows the owner's `autoCompactWindow` but sits below it: once that point
# passes 375k, the plugin asks later than 300k, and only this guard holds the
# thread there. The hook lives in the super agent folder's settings, so it reaches
# no other session.
#
#   compact-guard [--ledger <file>]      (the Stop JSON on stdin)
#
# The log is `compact-guard.jsonl` beside the ledger (the default state
# directory's without --ledger): a line `{at, event}` for each `block`, each `pass`,
# each `queued` stop and each stop it could not judge (`unjudged`, with a `why`). A hook
# that cannot read the context (no `jq`, an input that is no JSON, no
# transcript, no real call in its tail) allows the stop: a guard rail, never a
# gate on the turn. Written by `setup.sh --write` and every handover into the
# super agent folder's generated settings.
#
# contract: bare-run
# stdout: a block prints {decision: "block", reason}; anything else prints nothing
# exit: 0 the stop is allowed, or blocked by the decision on stdout · 2 a usage
#       error, which the generated entry swallows (`|| true`): a Stop hook's exit
#       2 blocks the stop
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$here/lib/hook-log.sh" || exit 0
log=$(sa_hook_log_file compact-guard "$@")
log() { sa_hook_log "$log" "$@"; }
unjudged() { log unjudged "$1"; exit 0; }

command -v jq >/dev/null 2>&1 || unjudged "no jq"
source "$here/_lib.sh" || unjudged "cannot source _lib.sh"
source "$here/lib/context.sh" || unjudged "cannot source lib/context.sh"
usage='usage: compact-guard [--ledger <file>]'
sa_help "$usage" "$@"
while [ $# -gt 0 ]; do
  case $1 in
    --ledger) sa_flag_value "$usage" "${2:-}" ;;
    *) sa_tooling "$usage" ;;
  esac
  shift 2
done
limit=$sa_context_limit
input=$(cat)
active=$(jq -r 'if type == "object" and (.stop_hook_active | type) == "boolean" then .stop_hook_active else error("no boolean stop_hook_active") end' <<<"$input" 2>/dev/null) \
  || unjudged "the hook input is not a JSON object with a boolean stop_hook_active"
path=$(jq -r '.transcript_path | strings' <<<"$input" 2>/dev/null)
[ -n "$path" ] && [ -r "$path" ] || unjudged "the hook input names no readable transcript"
# The tail holds the last call of a transcript too large to read whole.
entries=$(tail -n 400 "$path")
ctx=$(printf '%s\n' "$entries" | jq -R "$sa_jq_real_call"' fromjson? // empty | select(real_call and (.message.usage | type) == "object") | .message.usage
  | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)' 2>/dev/null | tail -n 1)
case $ctx in ''|*[!0-9]*) unjudged "no real call with a usage in the transcript's tail" ;; esac
[ "$ctx" -gt "$limit" ] || exit 0
if [ "$active" = true ]; then log pass; exit 0; fi
queued=$(printf '%s\n' "$entries" | jq -nR '[inputs | fromjson? | select(type == "object" and (.isSidechain | not))]
  | ([.[] | select(.type == "user") | .promptId] | last) as $turn
  | [.[] | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name == "mcp__smart-compact__compact_now") | .id] as $calls
  | $turn != null and any(.[] | select(.type == "user" and .promptId == $turn) | .message.content[]?;
      .type == "tool_result" and .is_error != true and IN(.tool_use_id; $calls[]) and (.content | tostring | startswith("Compaction queued")))' 2>/dev/null)
if [ "$queued" = true ]; then log queued; exit 0; fi

log block
jq -cn --argjson c "$ctx" --argjson l "$limit" '{decision: "block", reason: ("Compact guard: the context is \($c / 1000 | floor)k, over the \($l / 1000 | floor)k point. Call compact_now (mcp__smart-compact__compact_now) with instructions: \"Keep only what the ledger does not hold: the owner'"'"'s unanswered asks and rulings not yet recorded in it.\" and resume: \"Resume the super-agent loop: run SKILL.md'"'"'s After a restart or compaction step.\", then end the turn.")}'
exit 0
