#!/usr/bin/env bash
# super-agent's need threads, answers and cleanup (#1398): the thread ends on `Answer: <n>`
# (or `Answer: other` with the owner's words above it), a script checks the number against
# the need's options and records it as the owner's ruling, reconcile prints it as an owed
# action, and the watcher exits on it. An answer given elsewhere (the pinned thread, `back`)
# leaves a cleanup row until the need thread is settled, and a late answer is dropped with
# one line. Starting is in tests/super-agent-need-thread.test.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-need-thread-lib.sh

# started: need 88 raised while away, its thread th-new-1 asking the owner
started() {
  fresh; need88
  SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
  S >/dev/null
  th th-new-1 1 false
  NT poll >/dev/null
}
rows() { R | jq -r '[.escalate[] | select(.reason | startswith("need-")) | "\(.key) \(.reason) \(.thread // "-")"] | join(",")'; }
ruling() { jq -r '.rulings[-1].text // empty' "$led"; }

# --- an answer inside the options -----------------------------------------------------
started
th th-new-1 0 false $'Held, as you said.\nAnswer: 2'
out=$(NT poll)
check "Answer: 2 is printed as one line to tell" '["widgets#88: the owner answered 2 (Hold it) in its need thread"]' "$(jq -c .new <<<"$out")"
check "recorded on the need as the owner's choice" '{"option":2,"label":"Hold it","consequence":"fix the finding first"}' "$(nthread 88 | jq -c .answer)"
check "and as the owner's ruling" "widgets#88: the owner answered 2 (Hold it) in its need thread" "$(ruling)"
check "its thread leaves the current slot for closing, why answered" '{"id":null,"closing":[{"id":"th-new-1","why":"answered","dropped":false}]}' "$(nthread 88 | jq -c '{id, closing}')"
check "the poll owes the answer and the thread's cleanup" "need-answered,need-thread-cleanup" "$(jq -r '[.owed[].reason] | join(",")' <<<"$out")"
check "reconcile prints both owed rows" "$repo#88 need-answered -,$repo#88 need-thread-cleanup th-new-1" "$(rows)"
check "and the answer is the one news line, once" '[]' "$(NT poll | jq -c .new)"
th th-new-1 0 true $'Held, as you said.\nAnswer: 2'
check "settled with nothing pending, the cleanup row ends and the answer stays owed" "$repo#88 need-answered -" "$(rows)"
check "and the thread leaves closing" '[]' "$(nthread 88 | jq -c .closing)"

# --- a number outside the options is refused ------------------------------------------
started
th th-new-1 0 false $'Answer: 7'
out=$(NT poll)
check "Answer: 7 of two options is refused with one line" '["acme/widgets#88: Answer: 7 refused: its options are 1 to 2"]' "$(jq -c .new <<<"$out")"
check "nothing is recorded" 'null 0' "$(nthread 88 | jq -c .answer) $(jq '.rulings | length' "$led")"
check "its thread is closed, why refused, and cleaned up" "refused need-thread-cleanup" "$(nthread 88 | jq -r '.closing[0].why') $(jq -r '[.owed[].reason] | join(",")' <<<"$out")"

# --- Answer: other returns the owner's words ------------------------------------------
started
th th-new-1 0 false $'Not now,\nask me again on Friday.\nAnswer: other'
out=$(NT poll)
check "Answer: other records the words above it" '{"other":"Not now,\nask me again on Friday."}' "$(nthread 88 | jq -c .answer)"
check "the ruling carries them on one line" "widgets#88: the owner answered in their own words in its need thread: Not now, ask me again on Friday." "$(ruling)"
check "the owed answer names them" "their own words: Not now,
ask me again on Friday." "$(jq -r '.owed[] | select(.reason == "need-answered") | .detail' <<<"$out")"
started
check "a last line that is not exactly an Answer line is no answer" 'null' "$(th th-new-1 0 false $'I would pick Answer: 1'; NT poll >/dev/null; nthread 88 | jq -c .answer)"

# --- answered elsewhere: the first answer wins ----------------------------------------
started
L answer 2 >/dev/null
check "an answer in the pinned thread closes the need thread's slot, why elsewhere" '{"id":null,"closing":[{"id":"th-new-1","why":"elsewhere","dropped":false}]}' "$(nthread 88 | jq -c '{id, closing}')"
check "reconcile prints a cleanup row" "$repo#88 need-thread-cleanup th-new-1" "$(rows)"
check "which repeats while the question is pending" "$repo#88 need-thread-cleanup th-new-1" "$(rows)"
th th-new-1 0 false $'Answer: 1'
check "a late answer is dropped with one line" '["acme/widgets#88: dropped a late answer in need thread th-new-1: the need was already answered elsewhere"]' "$(R | jq -c .need_threads)"
check "once: it is not told again, and nothing was recorded" '[] null' "$(R | jq -c .need_threads) $(nthread 88 | jq -c .answer)"
check "the row stays until the thread is settled" "$repo#88 need-thread-cleanup th-new-1" "$(rows)"
th th-new-1 0 true $'Answer: 1'
check "settled, it ends" "" "$(rows)"

# --- back closes every need thread -----------------------------------------------------
started
P back >/dev/null
check "typing back closes the current slot, why back" '{"id":null,"closing":[{"id":"th-new-1","why":"back","dropped":false}]}' "$(nthread 88 | jq -c '{id, closing}')"
check "and prints its cleanup row until settled" "$repo#88 need-thread-cleanup th-new-1" "$(rows)"
th th-new-1 0 true
check "settled, it ends" "" "$(rows)"

# --- a need cleared keeps its threads' cleanup ----------------------------------------
started
L unneed $repo#88 >/dev/null
check "unneed keeps the need thread on the cleared row, its id closed" '{"id":null,"closing":[{"id":"th-new-1","why":"cleared","dropped":false}]}' \
  "$(jq -c '.cleared_needs[0].need_thread | {id, closing}' "$led")"
check "and its cleanup row prints" "$repo#88 need-thread-cleanup th-new-1" "$(rows)"

# --- a new action on the key is a new need ---------------------------------------------
started
L need $repo#88 --action "Merge widgets#88 with 2 review findings open" --reason merge-gate --why "two findings are open" \
  --option "Merge it: the findings are minor" --option "Hold it: fix them first" >/dev/null
check "its slot is empty, the old thread carried to closing, why replaced" '{"id":null,"answer":null,"closing":[{"id":"th-new-1","why":"replaced","dropped":false}]}' "$(nthread 88 | jq -c '{id, answer, closing}')"
started
L need $repo#88 --action "Merge widgets#88 with 1 review finding open" --reason merge-gate --why "one finding, as before" \
  --option "Merge it: the finding is minor" --option "Hold it: fix the finding first" >/dev/null
check "a repeat of the same action keeps its need thread" "th-new-1" "$(nthread 88 | jq -r .id)"

# --- the watcher exits on an answer ------------------------------------------------------
started
L add --repo $repo --number 5 --thread t-5 --worktree /wt/5 --branch b-5 >/dev/null
L set "$repo#5" observed '{"status":"running","run_count":1,"pending":0,"pr":{"number":null,"state":"none"}}' >/dev/null
sa_thread t-5 running 1 0 /wt/5 b-5; sa_pr $repo b-5 none
th th-new-1 0 false $'Answer: 1'
out=$(bash "$s/watch.sh" --ledger "$led" --fleet "$fleet" --interval 1 --recheck 0 --timeout 5 | sed -n 1p)
check "the watcher exits with need-answered when the need thread's last line is Answer: 1" 'null need-answered ["widgets#88: the owner answered 1 (Merge it) in its need thread"]' \
  "$(jq -r '[(.key // "null"), .event, (.lines | tojson)] | join(" ")' <<<"$out")"
check "after the poll recorded it" '{"option":1,"label":"Merge it","consequence":"the finding is minor"}' "$(nthread 88 | jq -c .answer)"

finish
