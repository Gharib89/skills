#!/usr/bin/env bash
# super-agent's compact guard (#1395): a Stop hook that reads the context of the
# pinned thread's last call from the transcript and, once it passes 150k, blocks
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
{ call 5 1000 140000; call 6 2000 150001; } > "$tr"
out=$(H "$(stop)"); rc=$?
check_rc "a context over 150k exits 0" 0 "$rc"
check "it blocks the stop" block "$(jq -r .decision <<<"$out")"
check "naming the context, the compact_now tool, the ledger-only instruction and the resume line" "true true true true" \
  "$(jq -r '.reason | "\(contains("152k")) \(contains("compact_now")) \(contains("only what the ledger does not")) \(contains("Resume the super-agent loop: run SKILL.md'"'"'s After a restart or compaction step."))"' <<<"$out")"
check "the block is logged" block "$(jq -r .event "$log")"

rm -f "$log"; { call 5 1000 140000; call 5 0 149995; } > "$tr"
out=$(H "$(stop)"); rc=$?
check "a context of exactly 150k says nothing" "0 empty" "$rc $([ -z "$out" ] && echo empty || echo said)"
check "and logs nothing" absent "$([ -e "$log" ] && echo present || echo absent)"

{ call 5 1000 140000; call 6 2000 147994; call 0 0 0 '<synthetic>'; } > "$tr"
check "the context is the last real call's, a synthetic entry aside" "" "$(H "$(stop)")"
{ call 5 1000 160000; call 6 2000 100000; } > "$tr"
check "it is the last call's, so a context that fell after a compaction passes" "" "$(H "$(stop)")"

# --- the second stop passes ------------------------------------------------------
rm -f "$log"; { call 5 1000 200000; } > "$tr"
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
rm -f "$log"; { call 5 1000 200000; } > "$tr"
out=$(PATH=$tmp/nojq bash "$s/compact-guard.sh" --ledger "$led" <<<"$(stop)"); rc=$?
check "with no jq it allows and still logs" "0 empty unjudged" "$rc $([ -z "$out" ] && echo empty || echo said) $(jq -r .event "$log" 2>/dev/null)"

check "the point and the real-call filter live in lib/context.sh alone, which the guard and the scorecard both source" "1 0" \
  "$(grep -l 'sa_context_limit=150000' $s/lib/*.sh | wc -l) $(grep -l '150000' $s/compact-guard.sh $s/scorecard.sh $s/scorecard.d/*.sh | wc -l)"

check "its hook entry swallows a usage error, since a Stop hook's exit 2 blocks the stop" 1 \
  "$(bash -c 'source "$1/_lib.sh"; sa_compact_guard_entry' _ "$PWD/$s" | jq -r '.hooks[0].command' | grep -c ' || true$')"

finish
