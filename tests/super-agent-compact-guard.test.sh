#!/usr/bin/env bash
# super-agent's compact guard (#1395): a Stop hook that reads the context of the
# pinned thread's last call from the transcript and, once it passes 300k, blocks
# the turn end once with the instruction to compact. Under the point it says
# nothing; a hook that cannot read the context allows the stop and logs why.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
led=$tmp/ledger.json log=$tmp/compact-guard.jsonl tr=$tmp/t.jsonl
# call <input> <cache write> <cache read> [<model>]: one assistant entry whose context is their sum.
call() { jq -cn --argjson i "$1" --argjson w "$2" --argjson r "$3" --arg m "${4:-claude-x}" \
  '{type: "assistant", isSidechain: false, message: {model: $m, usage: {input_tokens: $i, cache_creation_input_tokens: $w, cache_read_input_tokens: $r, output_tokens: 9}}}'; }
H() { bash "$s/compact-guard.sh" --ledger "$led" <<<"$1"; }
stop() { jq -cn --arg p "$tr" --argjson a "${1:-false}" '{hook_event_name: "Stop", stop_hook_active: $a, transcript_path: $p}'; }

# --- the contract every script keeps --------------------------------------------
out=$(bash "$s/compact-guard.sh" --help); rc=$?
check "--help opens with its usage line" "usage: compact-guard" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check_rc "--help exits 0" 0 "$rc"

# --- over and under the point -----------------------------------------------------
{ call 5 1000 140000; call 6 2000 297995; } > "$tr"
out=$(H "$(stop)"); rc=$?
check_rc "a context of 300001 exits 0" 0 "$rc"
check "it blocks the stop" block "$(jq -r .decision <<<"$out")"
check "naming the context, the point, the compact_now tool, the ledger-only instruction and the resume line" "true true true true true" \
  "$(jq -r '.reason | "\(contains("context is 300k")) \(contains("over the 300k point")) \(contains("compact_now")) \(contains("only what the ledger does not")) \(contains("Resume the super-agent loop: run SKILL.md'"'"'s After a restart or compaction step."))"' <<<"$out")"
check "the block is logged" block "$(jq -r .event "$log")"

rm -f "$log"; { call 5 1000 140000; call 5 0 299995; } > "$tr"
out=$(H "$(stop)"); rc=$?
check "a context of exactly 300000 says nothing" "0 empty" "$rc $([ -z "$out" ] && echo empty || echo said)"
check "and logs nothing" absent "$([ -e "$log" ] && echo present || echo absent)"

{ call 5 1000 140000; call 6 2000 297994; call 0 0 0 '<synthetic>'; } > "$tr"
check "the context is the last real call's, a synthetic entry aside" "" "$(H "$(stop)")"
{ call 5 1000 310000; call 6 2000 100000; } > "$tr"
check "it is the last call's, so a context that fell after a compaction passes" "" "$(H "$(stop)")"

# --- a compaction this turn already queued --------------------------------------
# Entries as Claude Code 2.1.356 writes them: every user entry of a turn, its tool results included, carries that
# turn's `promptId`, and the results are the smart-compact plugin's (0.2.0) own words.
accepted='Compaction queued. End your turn now with a one-line status.'
refused='<tool_use_error>compact_now needs both `instructions` and `resume`, with `resume` non-empty; nothing was queued.</tool_use_error>'
prompt() { jq -cn --arg p "$1" '{type: "user", isSidechain: false, promptId: $p, message: {role: "user", content: "wake"}}'; }
# used <turn> <tool> <result> [<is_error>]: a tool call over the point and its result.
used() { jq -cn --arg p "$1" --arg n "$2" --arg r "$3" --argjson e "${4:-false}" \
  '{type: "assistant", isSidechain: false, message: {model: "claude-x", usage: {input_tokens: 5, cache_read_input_tokens: 310000}, content: [{type: "tool_use", id: "toolu_\($p)", name: $n, input: {}}]}},
   {type: "user", isSidechain: false, promptId: $p, message: {role: "user", content: [{type: "tool_result", tool_use_id: "toolu_\($p)", content: $r} + (if $e then {is_error: true} else {} end)]}}'; }
cn=mcp__smart-compact__compact_now
# says <name> <want>: what the guard decides on the transcript, and the one event it logs.
says() { rm -f "$log"; out=$(H "$(stop)"); check "$1" "$2" "$([ -z "$out" ] && echo silent || jq -r .decision <<<"$out") $(jq -r .event "$log")"; }

{ prompt t1; used t1 $cn "$accepted"; call 5 0 310000; } > "$tr"
says "a compaction queued this turn allows the stop, says nothing and logs its own event" "silent queued"
{ prompt t1; used t1 $cn "$accepted"; prompt t2; call 5 0 310000; } > "$tr"
says "a compaction queued in an earlier turn may have been dropped, so the stop is blocked" "block block"
{ prompt t1; used t1 $cn "$refused" true; call 5 0 310000; } > "$tr"
says "a refused compact_now queued nothing, so the stop is blocked" "block block"
{ prompt t1; used t1 Bash "$accepted"; call 5 0 310000; } > "$tr"
says "another tool's result with the same words is no queued compaction" "block block"
{ prompt t1; used t1 $cn "$accepted"; call 5 0 310000; } | jq -c 'del(.promptId)' > "$tr"
says "with no turn id to tell the turns apart, the stop is blocked" "block block"
{ prompt t1; used t1 $cn "No Compaction queued: the session is headless"; call 5 0 310000; } > "$tr"
says "with a result that only holds the plugin's words, the stop is blocked" "block block"

# --- the second stop passes ------------------------------------------------------
rm -f "$log"; { call 5 1000 350000; } > "$tr"
out=$(H "$(stop true)")
check "the stop after a block (a stop hook already active) passes" "" "$out"
check "and logs the pass" pass "$(jq -r .event "$log")"

# --- a hook that cannot read the context allows and logs --------------------------
unjudged() { out=$(H "$1"); rc=$?; check "$2: allows the stop" "0 empty" "$rc $([ -z "$out" ] && echo empty || echo said)"
  check "$2: logs it with a reason" "unjudged true" "$(tail -n 1 "$log" | jq -r '"\(.event) \(.why != null)"')"; }
rm -f "$log"
unjudged "$(jq -cn '{stop_hook_active: false}')" "no transcript path"
unjudged "$(jq -cn --arg p "$tmp/missing.jsonl" '{stop_hook_active: false, transcript_path: $p}')" "a missing transcript"
: > "$tr"; unjudged "$(stop)" "an empty transcript"
printf 'not json\n' > "$tr"; unjudged "$(stop)" "a transcript with no JSON"
unjudged 'not json' "an input that is no JSON"
mkdir -p "$tmp/nojq"
for t in bash date dirname cat mkdir; do ln -s "$(command -v $t)" "$tmp/nojq/$t"; done
rm -f "$log"; { call 5 1000 350000; } > "$tr"
out=$(PATH=$tmp/nojq bash "$s/compact-guard.sh" --ledger "$led" <<<"$(stop)"); rc=$?
check "with no jq it allows and still logs" "0 empty unjudged" "$rc $([ -z "$out" ] && echo empty || echo said) $(jq -r .event "$log" 2>/dev/null)"

check "the point and the real-call filter live in lib/context.sh alone, which the guard and the scorecard both source" "1 0" \
  "$(grep -l 'sa_context_limit=300000' $s/lib/*.sh | wc -l) $(grep -l '300000' $s/compact-guard.sh $s/scorecard.sh $s/scorecard.d/*.sh | wc -l)"

check "its hook entry swallows a usage error, since a Stop hook's exit 2 blocks the stop" 1 \
  "$(bash -c 'source "$1/_lib.sh"; sa_compact_guard_entry' _ "$PWD/$s" | jq -r '.hooks[0].command' | grep -c ' || true$')"

finish
