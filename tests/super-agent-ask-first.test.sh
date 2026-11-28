#!/usr/bin/env bash
# super-agent's ask-first log (#1389): the observe hook logs each of the four ask-first
# classes, a fix in a flagged turn and the other three in any turn, with whether the
# ledger held a ruling, a cleared need or the standing parent exception for it before the
# call. The hook refuses nothing: it cannot tell a told call from an untold one.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
led=$tmp/ledger.json log=$tmp/question-flag.jsonl
Lg() { bash "$s/ledger.sh" --ledger "$led" "$@"; }
F() { bash "$s/question-flag.sh" --ledger "$led" <<<"$1" >/dev/null; }
O() { bash "$s/observe.sh" --ledger "$led" <<<"$1"; }
prompt() { jq -cn --arg p "$1" --arg id "$2" '{hook_event_name: "UserPromptSubmit", prompt: $p, prompt_id: $id}'; }
bash_call() { jq -cn --arg c "$1" --arg id "$2" '{hook_event_name: "PreToolUse", prompt_id: $id, tool_name: "Bash", tool_input: {command: $c}}'; }
mcp() { jq -cn --arg t "$1" --argjson in "$2" --arg id "$3" '{hook_event_name: "PreToolUse", prompt_id: $id, tool_name: $t, tool_input: $in}'; }
asked() { jq -rs '[.[] | select(.event == "ask-first") | "\(.class) \(.before)"] | join(" | ")' "$log" 2>/dev/null; }

Lg add --repo acme/widgets --number 7 --thread th-7 --worktree /w/7 --branch b7 >/dev/null

# --- each class in an unflagged turn, nothing before it --------------------------
rows=(
  "issue|$(bash_call 'gh issue close 9 --repo acme/widgets' p1)"
  "issue|$(bash_call 'gh issue edit 9 --repo acme/widgets --add-label wontfix' p1)"
  "issue|$(bash_call 'gh api -X POST repos/acme/widgets/issues/9/labels -f labels[]=bug' p1)"
  "issue|$(bash_call 'gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed' p1)"
  "issue|$(mcp mcp__t3-code__set_issue_state '{"number":9,"state":"closed"}' p1)"
  "thread|$(mcp mcp__t3-code__t3_thread_interrupt '{"threadId":"th-7"}' p1)"
  "thread|$(bash_call 't3 thread interrupt th-7' p1)"
  "fleet|$(bash_call "bash $s/fleet.sh --fleet f pin acme/widgets box" p1)"
  "fleet|$(bash_call "bash $s/fleet.sh --fleet f unpin acme/widgets" p1)"
  "fleet|$(bash_call "bash $s/fleet.sh --fleet f slots box 3" p1)"
)
for row in "${rows[@]}"; do
  class=${row%%|*} input=${row#*|}
  rm -f "$log"
  out=$(O "$input"); rc=$?
  check "a $class call in an unflagged turn passes" "0 " "$rc $out"
  check "and is logged as ask-first $class, untold ($(jq -r '.tool_input.command // .tool_name' <<<"$input"))" "$class null" "$(asked)"
done
rm -f "$log"
for c in "gh issue view 9" "gh issue comment 9 -b hi" "bash $s/fleet.sh --help" "bash $s/ledger.sh --ledger l rethread acme/widgets#7 --thread th-8" "git push"; do
  O "$(bash_call "$c" p1)" >/dev/null
done
check "a read, a comment, a rethread (the stall ladder's call) and a push are no ask-first call" "" "$(asked)"

# --- the fix class: any changing call in a flagged turn ---------------------------
rm -f "$log"; F "$(prompt 'why did 7 stall?' p2)"
O "$(bash_call 'git push origin main' p2)" >/dev/null
check "a changing call in a flagged turn is an ask-first fix" "fix null" "$(asked)"
check "and keeps its changing line" 1 "$(jq -s '[.[] | select(.event == "changing")] | length' "$log")"
rm -f "$log"; F "$(prompt 'why is 9 open?' p3)"
O "$(bash_call 'gh issue close 9' p3)" >/dev/null
check "a call of another class in a flagged turn takes that class" "issue null" "$(asked)"

# --- what came before: a cleared need, a ruling, the parent exception ------------
rm -f "$log"
Lg need acme/widgets#9 --action "close acme/widgets#9 as not planned" --reason ask-first --why "the owner asked why 9 is open" --option "close it: the issue closes" --option "leave it: nothing changes" >/dev/null
O "$(bash_call 'gh issue close 9 --repo acme/widgets' p4)" >/dev/null
check "an open need is not a told one" "issue null" "$(asked)"
Lg unneed acme/widgets#9 >/dev/null
check "unneed keeps the cleared need, with its time" "acme/widgets#9 ask-first true" \
  "$(jq -r '.cleared_needs[-1] | "\(.key) \(.reason) \(.cleared | test("^20[0-9-]+T"))"' "$led")"
rm -f "$log"
O "$(bash_call 'gh issue close 9 --repo acme/widgets' p4)" >/dev/null
check "after the need is cleared the close is logged told by a cleared need" "issue cleared-need" "$(asked)"
rm -f "$log"
O "$(mcp mcp__t3-code__t3_thread_interrupt '{"threadId":"th-7"}' p4)" >/dev/null
check "a cleared need on another key tells nothing about this one" "thread null" "$(asked)"
Lg ruling "owner: stop acme/widgets#7, it is on the wrong branch" >/dev/null
rm -f "$log"
O "$(mcp mcp__t3-code__t3_thread_interrupt '{"threadId":"th-7"}' p4)" >/dev/null
check "a live ruling naming the thread's entry tells it" "thread ruling" "$(asked)"
Lg ruling "owner: pin acme/widgets to box" >/dev/null
rm -f "$log"
O "$(bash_call "bash $s/fleet.sh --fleet f pin acme/widgets box" p4)" >/dev/null
check "a live ruling naming the repo tells a fleet change" "fleet ruling" "$(asked)"
jq '.parents_offered = ["acme/widgets#40"]' "$led" > "$tmp/l" && mv "$tmp/l" "$led"
rm -f "$log"
O "$(bash_call 'gh api -X PATCH repos/acme/widgets/issues/40 -f state=closed -f state_reason=completed' p4)" >/dev/null
check "closing an offered spec parent is the standing exception" "issue standing" "$(asked)"

# --- near misses: another ticket, another repo, quoted text, a flag before the verb --
jq '.cleared_needs = [{key: "acme/widgets#90", action: "close acme/widgets#90", reason: "ask-first", cleared: "2026-11-28T00:00:00Z"}]
  | .parents_offered = ["other/repo#40"] | .rulings = []' "$led" > "$tmp/l" && mv "$tmp/l" "$led"
rm -f "$log"
O "$(bash_call 'gh issue close 9 --repo acme/widgets' p6)" >/dev/null
check "a cleared need on #90 tells nothing about #9" "issue null" "$(asked)"
rm -f "$log"
O "$(bash_call 'gh issue close 40 --repo acme/widgets' p6)" >/dev/null
check "another repo's offered parent #40 is no standing exception" "issue null" "$(asked)"
rm -f "$log"
O "$(bash_call 'gh issue close 90' p6)" >/dev/null
check "a bare #90 matches the cleared need's ticket" "issue cleared-need" "$(asked)"
rm -f "$log"
O "$(bash_call 'echo "gh issue close 5"; git log --grep "t3 thread interrupt"' p6)" >/dev/null
check "a call named inside quotes is no ask-first call" "" "$(asked)"
rm -f "$log"
O "$(bash_call 'gh issue -R acme/widgets close 90' p6)" >/dev/null
check "a flag before the verb still reads the close and its ticket" "issue cleared-need" "$(asked)"
rm -f "$log"
O "$(bash_call 'bash -c "gh issue close 7"; sh -c '"'t3 thread interrupt th-x'"'' p6)" >/dev/null
check "a call wrapped in bash -c or sh -c is read" "issue null" "$(asked)"
jq '.cleared_needs = []' "$led" > "$tmp/l" && mv "$tmp/l" "$led"
Lg ruling "owner: close widgets#90 now" >/dev/null
rm -f "$log"
O "$(bash_call 'gh issue close 90 --repo acme/widgets' p6)" >/dev/null
check "a ruling naming widgets#90 tells the close of acme/widgets#90" "issue ruling" "$(asked)"
rm -f "$log"
O "$(bash_call 'bash -c "gh issue close 90 --repo acme/widgets"' p6)" >/dev/null
check "a wrapped call keeps its subject" "issue ruling" "$(asked)"
rm -f "$log"
O "$(bash_call 'git commit -m "doc: sh -c '"'gh issue close 5'"'"' p6)" >/dev/null
check "a wrapper named inside a message is no ask-first call" "" "$(asked)"
jq '.rulings = [] | .cleared_needs = [{key: "acme/widgets#9", action: "approve a permission hold", reason: "permission-hold", cleared: "2026-11-28T00:00:00Z"}]' "$led" > "$tmp/l" && mv "$tmp/l" "$led"
rm -f "$log"
O "$(bash_call 'gh issue close 9 --repo acme/widgets' p6)" >/dev/null
check "a cleared need of another reason tells no ask-first call" "issue null" "$(asked)"
rm -f "$log"
O "$(bash_call 'gh --repo acme/widgets issue close 9' p-unflagged)" >/dev/null
check "a gh flag before issue in an unflagged turn is still logged" "issue null" "$(asked)"

# --- a ledger it cannot read leaves the call untold, never refused ----------------
echo 'not json' > "$led"
rm -f "$log"
out=$(O "$(bash_call 'gh issue close 9' p5)"); rc=$?
check "an unreadable ledger still passes and logs the call" "0  issue null" "$rc $out $(asked)"

finish
