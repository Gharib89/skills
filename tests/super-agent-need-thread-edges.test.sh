#!/usr/bin/env bash
# super-agent's need threads at their edges (#1398): the Answer line read through the markdown a
# model puts around it, a thread deleted by the owner, an answer in a thread the reminder closed,
# and a start that failed (tried again) or may have made a thread it did not name (never again).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-need-thread-lib.sh

started() {
  fresh; need88
  SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
  S >/dev/null
  th th-new-1 1 false
  NT poll >/dev/null
}
answer_of() { started; th th-new-1 0 false "$1"; NT poll >/dev/null; nthread 88 | jq -c '.answer.option // .answer'; }

# --- the Answer line, through markdown -----------------------------------------------------
check "a backticked Answer line is read" 1 "$(answer_of $'Merging.\n`Answer: 1`')"
check "a bold one is read" 1 "$(answer_of '**Answer: 1**')"
check "one closing on a period is read" 1 "$(answer_of 'Answer: 1.')"
check "a quoted one is read" 1 "$(answer_of '> Answer: 1')"
check "a near miss with no space is no answer" null "$(answer_of 'Answer:1')"
check "a near miss naming two options is no answer" null "$(answer_of 'Answer: 1 or 2')"
check "a near miss in another word is no answer" null "$(answer_of 'Answers: 1')"
started
jq -c '.messages = [{role: "assistant", text: ["Held.", {type: "text", text: "Answer: 2"}]}]' "$SA_FAKE/threads/th-new-1.json" > "$tmp/t" && mv "$tmp/t" "$SA_FAKE/threads/th-new-1.json"
check "a text of parts is read as the parts joined" 2 "$(NT poll >/dev/null; nthread 88 | jq -c .answer.option)"
fresh; need88
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
S >/dev/null
jq -c '.thread.pendingRequestCount = null' "$SA_FAKE/threads/th-new-1.json" > "$tmp/t" && mv "$tmp/t" "$SA_FAKE/threads/th-new-1.json"
check "a null pending count reads as none, with no shell error, and the poll still answers" '0 false' \
  "$(NT poll 2>&1 >/dev/null; echo $?) $(nthread 88 | jq -r .asked)"

# --- a thread the owner deleted ------------------------------------------------------------
started
rm "$SA_FAKE/threads/th-new-1.json"
check "a deleted current thread is let go, its id cleared with no cleanup row" $'null\n[]\ngone' \
  "$(out=$(NT poll); nthread 88 | jq -c '.id'; jq -c '.owed' <<<"$out"; jq -r 'select(.event == "gone") | .event' "$ntlog")"
started
P back >/dev/null
rm "$SA_FAKE/threads/th-new-1.json"
check "a deleted closing thread leaves, so its cleanup row ends" '[]' "$(NT poll | jq -c .owed)"

# --- an answer in a thread the reminder closed ---------------------------------------------
started
NT raise $repo#88 --reminder >/dev/null
th th-new-1 0 false $'Answer: 1'
out=$(NT poll)
check "it is the first answer to the open need, so it is recorded" 1 "$(nthread 88 | jq -c .answer.option)"
check "and told once" '["widgets#88: the owner answered 1 (Merge it) in its need thread"]' "$(jq -c .new <<<"$out")"
check "the reminder's thread closes, why answered, and the first is marked read" \
  '[{"id":"th-new-1","why":"reminder","dropped":true},{"id":"th-new-2","why":"answered","dropped":false}]' "$(nthread 88 | jq -c .closing)"
check "a second poll records nothing more" '[] 1' "$(NT poll | jq -c .new) $(jq '.rulings | length' "$led")"

# --- starts that fail ------------------------------------------------------------------------
fresh; need88
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
printf '{"need_thread": {"command": "exit 1", "fallback": "exit 1"}}\n' > "$fleet"
NT raise $repo#88 >/dev/null
check "both commands failing leaves no thread, a failed line and a retry" 'null true failed' \
  "$(nthread 88 | jq -r '"\(.id) \(.retry)"') $(jq -r 'select(.event == "failed") | .event' "$ntlog")"
printf '{}\n' > "$fleet"
NT poll >/dev/null
check "the next poll starts it" "th-new-1 false" "$(nthread 88 | jq -r '"\(.id) \(.retry)"')"
fresh; need88
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
printf '{"need_thread": {"command": "echo started", "fallback": "touch %s/fallback-ran"}}\n' "$tmp" > "$fleet"
NT raise $repo#88 >/dev/null
check "a start that exits 0 naming no thread starts no fallback at once and is not tried again" 'null false unknown no-fallback' \
  "$(nthread 88 | jq -r '"\(.id) \(.retry)"') $(jq -r 'select(.event == "unknown") | .event' "$ntlog") $([ -e "$tmp/fallback-ran" ] && echo fallback || echo no-fallback)"
NT poll >/dev/null
check "nor does a poll inside the wait" 'no-fallback' "$([ -e "$tmp/fallback-ran" ] && echo fallback || echo no-fallback)"
SA_NOW=$(at '2026-11-23 14:06'); NT poll >/dev/null
check "past the wait, a poll runs the notify-only fallback once" 'fallback null' \
  "$([ -e "$tmp/fallback-ran" ] && echo fallback || echo no-fallback) $(nthread 88 | jq -c .unknown)"
rm -f "$tmp/fallback-ran"; SA_NOW=$(at '2026-11-23 14:20'); NT poll >/dev/null
check "and never again" 'no-fallback' "$([ -e "$tmp/fallback-ran" ] && echo fallback || echo no-fallback)"

# --- no `timeout` on PATH (default macOS) ----------------------------------------------------
mkdir -p "$tmp/empty"
check "with no timeout on PATH a bounded call runs unbounded" hi \
  "$(source "$s/lib/remote.sh"; PATH=$tmp/empty sa_bounded 5 echo hi)"

# --- the ledger lock is not held over a thread read ------------------------------------------
fresh; need88; need55
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
S >/dev/null
th th-new-1 1 false; th th-new-2 1 false
mkdir -p "$tmp/wrap"
printf '#!/usr/bin/env bash\n[ "$1 $2" != "thread show" ] || [ ! -e "%s.lock" ] || echo locked >> "%s/locked"\nexec "%s/bin/t3" "$@"\n' \
  "$led" "$tmp" "$tmp" > "$tmp/wrap/t3"
chmod +x "$tmp/wrap/t3"
PATH="$tmp/wrap:$PATH" NT poll >/dev/null
check "a poll that marked one need asked reads the next thread with the ledger unlocked" 'true true none' \
  "$(nthread 88 | jq -r .asked) $(nthread 55 | jq -r .asked) $([ -e "$tmp/locked" ] && echo locked || echo none)"

# --- a start runs with the ledger unlocked, its need claimed ------------------------------------
fresh; need88
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
rm -f "$tmp/locked"
printf '#!/usr/bin/env bash\n[ "$1 $2" != "thread start" ] || [ ! -e "%s.lock" ] || echo locked >> "%s/locked"\nexec "%s/bin/t3" "$@"\n' \
  "$led" "$tmp" "$tmp" > "$tmp/wrap/t3"
PATH="$tmp/wrap:$PATH" S >/dev/null
check "a raise starts its thread with the ledger unlocked, and the claim is gone after" 'th-new-1 none null' \
  "$(nthread 88 | jq -r .id) $([ -e "$tmp/locked" ] && echo locked || echo none) $(nthread 88 | jq -c .starting)"
fresh; need88
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
printf '#!/usr/bin/env bash\nif [ "$1 $2" = "thread start" ]; then SA_LOCK_TRIES=20 bash "%s/ledger.sh" --ledger "%s" answer "88 1" >/dev/null 2>&1; echo $? > "%s/answer-rc"; fi\nexec "%s/bin/t3" "$@"\n' \
  "$PWD/$s" "$led" "$tmp" "$tmp" > "$tmp/wrap/t3"
PATH="$tmp/wrap:$PATH" S >/dev/null
check "an answer typed during the start is written, and the thread it made only closes" '0 null [{"id":"th-new-1","why":"elsewhere","dropped":false}]' \
  "$(cat "$tmp/answer-rc") $(nthread 88 | jq -c .id) $(nthread 88 | jq -c .closing)"
# mid_start <command>: the wrapper t3 runs <command> once, as the first thread start begins
mid_start() {
  printf '#!/usr/bin/env bash\nif [ "$1 $2" = "thread start" ] && [ ! -e "%s/mid-ran" ]; then touch "%s/mid-ran"; %s >/dev/null 2>&1; fi\nexec "%s/bin/t3" "$@"\n' \
    "$tmp" "$tmp" "$1" "$tmp" > "$tmp/wrap/t3"
  chmod +x "$tmp/wrap/t3"; rm -f "$tmp/mid-ran"
}
for c in "unneed|bash $PWD/$s/ledger.sh --ledger $led unneed $repo#88|cleared_needs|cleared" \
    "need|bash $PWD/$s/ledger.sh --ledger $led need $repo#88 --action 'Close widgets#88 instead' --reason merge-gate --why 'asked again' --option 'Close it: done' --option 'Keep it: open'|needs|replaced" \
    "back|bash $PWD/$s/need-thread.sh --ledger $led --fleet $fleet back|needs|back"; do
  IFS='|' read -r name cmd list why <<<"$c"
  fresh; need88
  SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
  mid_start "$cmd"
  PATH="$tmp/wrap:$PATH" S >/dev/null
  check "$name during the start: the thread it made only closes, why $why" "null [{\"id\":\"th-new-1\",\"why\":\"$why\",\"dropped\":false}] null" \
    "$(jq -c --arg l "$list" --arg k "$repo#88" '[.[$l][] | select(.key == $k)] | last | .need_thread | "\(.id // null | tojson) \(.closing | tojson) \(.starting // null | tojson)"' -r "$led")"
done
for c in '13:58:01:0' '13:58:00:1'; do
  IFS=: read -r h m sec want <<<"$c"
  fresh; need88
  SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
  jq -c --arg at "2026-11-23T$h:$m:${sec}Z" '.needs[0].need_thread = {starting: {at: $at, pid: 1}}' "$led" > "$tmp/t" && mv "$tmp/t" "$led"
  P away >/dev/null
  check "posture away with a claim $((120 - 10#$sec)) seconds old starts $want threads (the bound is 120)" "$want" "$(starts)"
done
fresh; need88
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
printf '#!/usr/bin/env bash\n[ "$1 $2" != "thread start" ] || [ ! -e "%s.lock" ] || echo locked >> "%s/plocked"\nexec "%s/bin/t3" "$@"\n' \
  "$post" "$tmp" "$tmp" > "$tmp/wrap/t3"
chmod +x "$tmp/wrap/t3"
PATH="$tmp/wrap:$PATH" P away >/dev/null
check "posture away starts its threads with the posture file unlocked" 'none 1' "$([ -e "$tmp/plocked" ] && echo locked || echo none) $(starts)"

# --- posture reports the need threads it started, or why it could not ------------------------
fresh; need88
SA_NOW=$(at '2026-11-23 14:00')
check "away carries the threads it started" '["th-new-1"]' "$(P away | jq -c '[.need_threads.started[].thread]')"
fresh; need88
SA_NOW=$(at '2026-11-23 14:00')
printf '{"need_thread": 5}\n' > "$fleet"
check "a failed need-thread away is in the answer, not on stderr only" true "$(P away 2>/dev/null | jq -c '.need_threads | has("error")')"

finish
