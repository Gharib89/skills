#!/usr/bin/env bash
# The compact guard: a Stop hook that tells the pinned thread to compact at a
# wake's end once its context passes 150k tokens. The context is the last real
# call's input, cache write and cache read in the transcript the hook input
# names (`transcript_path`). Over the point it blocks the stop once with the
# `compact_now` call to make, carrying the instruction that holds the summary to
# what the ledger does not (the owner's unanswered asks and rulings not yet
# recorded) and the line that resumes the loop; the stop after that (`stop_hook_active`
# true) passes. Under the point it says nothing.
#
# 150k, not the owner's global smart-compact point: the smart-compact plugin
# compacted this thread at 228k to 262k, and a compaction lands on about 76k, so
# a thread held under 150k pays for its cached context on fewer calls. The hook
# lives in the super agent folder's settings, so it reaches no other session.
#
#   compact-guard [--ledger <file>]      (the Stop JSON on stdin)
#
# The log is `compact-guard.jsonl` beside the ledger (the default state
# directory's without --ledger): a line `{at, event}` for each block, each pass
# and each stop it could not judge (`event` `unjudged`, with a `why`). A hook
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
ctx=$(tail -n 400 "$path" | jq -R "$sa_jq_real_call"' fromjson? // empty | select(real_call and (.message.usage | type) == "object") | .message.usage
  | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)' 2>/dev/null | tail -n 1)
case $ctx in ''|*[!0-9]*) unjudged "no real call with a usage in the transcript's tail" ;; esac
[ "$ctx" -gt "$limit" ] || exit 0
if [ "$active" = true ]; then log pass; exit 0; fi

log block
jq -cn --argjson c "$ctx" --argjson l "$limit" '{decision: "block", reason: ("Compact guard: the context is \($c / 1000 | floor)k, over the \($l / 1000 | floor)k point. Call compact_now (mcp__smart-compact__compact_now) with instructions: \"Keep only what the ledger does not hold: the owner'"'"'s unanswered asks and rulings not yet recorded in it.\" and resume: \"Resume the super-agent loop: run SKILL.md'"'"'s After a restart or compaction step.\", then end the turn.")}'
exit 0
