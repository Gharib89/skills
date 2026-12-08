#!/usr/bin/env bash
# super-agent's need threads, starting (#1398): a blocking need raised while away reaches the
# phone as its own small thread. Who starts one and when (never at the desk or in off hours;
# `away` typed starts one per open blocking need), the texts it carries (title, reminder
# title, the question with its reason chip and options in order), the one reminder after 4
# working hours that closes the first thread, and a start that never reaches a pending
# request or fails falling back to a notify-only thread. Answers and cleanup are in
# tests/super-agent-need-thread-answer.test.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-need-thread-lib.sh

help=$(bash "$s/need-thread.sh" --help)
check "--help names the commands" 1 "$(grep -c 'raise <key> \[--reminder\]' <<<"$help")"
check_rc "no command is a usage error" 2 "$(NT >/dev/null 2>&1; echo $?)"

# --- who starts one -------------------------------------------------------------------
fresh; need88; offer41
SA_NOW=$(at '2026-11-23 14:00'); printf '{"present_until": 9999999999}\n' > "$post"
S >/dev/null
check "at the desk the message in the pinned thread is the whole ask: nothing started" 0 "$(starts)"

fresh; need88
SA_NOW=$(at '2026-11-23 22:00')
S >/dev/null
check "in off hours nothing is raised, so nothing is started" 0 "$(starts)"

fresh; need88; need55; offer41
SA_NOW=$(at '2026-11-23 14:00'); printf '{"present_until": 9999999999}\n' > "$post"
S >/dev/null
check "the owner types away: one thread per open blocking need, none for the offer" 2 "$(P away >/dev/null; starts)"
check "each need holds its thread" '["th-new-1","th-new-2",null]' "$(jq -c '[.needs[] | .need_thread.id // null]' "$led")"
P away >/dev/null
check "typing away again starts nothing more: a need holds one current id" 2 "$(starts)"

# --- what it says ---------------------------------------------------------------------
fresh; need88; need55
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
S >/dev/null
check "the start goes to the pinned thread's project, titled with the need as a question" \
  "t3 thread start proj-1 - --title Merge widgets#88 with 1 review finding open? --provider claudeAgent --model claude-haiku-5-5 --json" \
  "$(grep '^t3 thread start' "$SA_FAKE/calls" | sed -n 1p)"
msg=$SA_FAKE/started/th-new-1.msg
check "the chip is the need's reason" "Header (chip): merge-gate" "$(grep '^Header' "$msg")"
check "the question is the action and the why" "Question: Merge widgets#88 with 1 review finding open? Why: one finding is open." "$(grep '^Question' "$msg")"
check "the options are the labels with their consequences, in the needs-you order" \
  "1. Merge it: the finding is minor|2. Hold it: fix the finding first" "$(grep -E '^[0-9]\. ' "$msg" | paste -sd'|')"
check "the answer goes on a fixed last line" 1 "$(grep -c 'exact last line `Answer: <n>`' "$msg")"
check "and the owner's own words on another" 1 "$(grep -c 'exact last line `Answer: other`' "$msg")"
check "the chip is cut to the 12 characters the ask tool takes" "Header (chip): no-owner-ski" "$(grep '^Header' "$SA_FAKE/started/th-new-2.msg")"
check "the need holds its title, how it was started and when" '{"id":"th-new-1","title":"Merge widgets#88 with 1 review finding open?","via":"ask","asked":false}' \
  "$(nthread 88 | jq -c '{id, title, via, asked}')"

# --- the one reminder -----------------------------------------------------------------
fresh; need88
SA_NOW=$(at '2026-11-23 09:30'); away 09:10 17:00
S >/dev/null
th th-new-1 1 false
NT poll >/dev/null
SA_NOW=$(at '2026-11-23 13:00')
S >/dev/null
check "before 4 working hours there is no reminder thread" 1 "$(starts)"
SA_NOW=$(at '2026-11-23 13:45')
S >/dev/null
check "after 4 working hours a fresh thread is started" 2 "$(starts)"
check "titled ticket first" "t3 thread start proj-1 - --title widgets#88 still needs you: merge with 1 review finding open? --provider claudeAgent --model claude-haiku-5-5 --json" \
  "$(grep '^t3 thread start' "$SA_FAKE/calls" | sed -n 2p)"
check "the first is closed through the cleanup row: one current id, the old one in closing" '{"id":"th-new-2","closing":[{"id":"th-new-1","why":"reminder","dropped":false}]}' \
  "$(nthread 88 | jq -c '{id, closing}')"
SA_NOW=$(at '2026-11-23 16:00')
S >/dev/null
check "never a third" 2 "$(starts)"

# --- a start is judged by its pending request ------------------------------------------
fresh; need88
printf '{"need_thread": {"wait": 60}}\n' > "$fleet"
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
S >/dev/null
SA_NOW=$(at '2026-11-23 14:00:30'); NT poll >/dev/null
check "inside the wait, a start with no pending request yet is left alone" 1 "$(starts)"
SA_NOW=$(at '2026-11-23 14:02'); out=$(NT poll)
check "past the wait it falls back to a notify-only thread" 2 "$(starts)"
check "on the other agent, with the same title" "t3 thread start proj-1 - --title Merge widgets#88 with 1 review finding open? --provider codex --model gpt-6-luna --json" \
  "$(grep '^t3 thread start' "$SA_FAKE/calls" | sed -n 2p)"
check "which only repeats it" "Reply with exactly this line and do nothing else, run no tools: Merge widgets#88 with 1 review finding open?" "$(cat "$SA_FAKE/started/th-new-2.msg")"
check "the first moves to closing, why no question" '{"id":"th-new-2","via":"notify","closing":[{"id":"th-new-1","why":"no-question","dropped":false}]}' \
  "$(nthread 88 | jq -c '{id, via, closing}')"
check "the log tells it" "started,fallback" "$(jq -rs 'map(.event) | join(",")' "$ntlog")"

fresh; need88
printf '{"need_thread": {"wait": 60}}\n' > "$fleet"
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
S >/dev/null
th th-new-1 1 false
SA_NOW=$(at '2026-11-23 14:00:30'); NT poll >/dev/null
SA_NOW=$(at '2026-11-23 14:30'); NT poll >/dev/null
check "a start that reached its pending request is asked, and never falls back" "1 true" "$(starts) $(nthread 88 | jq -r .asked)"
check "the log tells it" "started,asked" "$(jq -rs 'map(.event) | join(",")' "$ntlog")"

fresh; need88
printf '{"need_thread": {"command": "exit 3"}}\n' > "$fleet"
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
S >/dev/null
check "a start command that fails falls back at once" "1 notify th-new-1" "$(starts) $(nthread 88 | jq -r '"\(.via) \(.id)"')"

fresh; need88
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
check_rc "a start that fails on both agents does not fail the status run" 0 "$(SA_T3_START_RC=1 S >/dev/null 2>&1; echo $?)"
check "the need holds no id, and the log says it failed" "null failed" "$(nthread 88 | jq -r .id) $(jq -rs 'map(.event) | join(",")' "$ntlog")"

# --- a need whose own thread already waits on the owner ---------------------------------
fresh; need88
L add --repo $repo --number 88 --thread t-88 --worktree /wt/88 --branch b-88 >/dev/null
jq -c --arg k "$repo#88" '.entries[$k].observed = {status: "running", run_count: 1, pending: 1, pr: {number: null, state: "none"}}' "$led" > "$led.new" && mv "$led.new" "$led"
SA_NOW=$(at '2026-11-23 14:00'); away 13:50 17:00
S >/dev/null
check "its own thread's pending request already shows as Input: none started" 0 "$(starts)"

# --- the fleet file is checked --------------------------------------------------------
printf '{"need_thread": {"wait": 0}}\n' > "$fleet"
check_rc "a wait that is not whole seconds, 1 or more, is refused" 2 "$(NT poll >/dev/null 2>&1; echo $?)"

finish
