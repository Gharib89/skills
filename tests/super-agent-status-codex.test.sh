#!/usr/bin/env bash
# super-agent's `status` and the Codex review limit (#1392): with --quota, a posted
# block gains one `Codex reviews:` line while the codex instance's reviews are
# limited (under a floor: paused until its reset; behind pace: large diffs only),
# after the Quota lines and before `Super agent on`. Like them it is no row: a
# state change alone posts no block.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
export XDG_CONFIG_HOME=$tmp/config
trap 'rm -rf "$tmp"' EXIT
led=$tmp/ledger.json
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }
S() { SA_NOW=1800000000 bash "$s/status.sh" --ledger "$led" "$@"; }
L add --repo Gharib89/skills --number 900 --thread t-900 --worktree /wt/900 --branch b-900 >/dev/null

# q <5h remaining> <weekly remaining> <weekly resets_at|null> [<instance extra json>]: a read with one codex instance
q() {
  jq -cn --argjson h "$1" --argjson w "$2" --argjson r "$3" --argjson x "${4:-{\}}" '{floors: {}, providers: {cx: ({driver: "codex", status: "available",
    buckets: [{id: "session", window: "5h", remaining: $h, resets: "9pm", resets_at: 1800003600},
              {id: "week", window: "weekly", remaining: $w, resets: "Nov 30", resets_at: $r}]} + $x)}}' > "$tmp/q.json"
}
codex() { S --quota "$tmp/q.json" --digest | jq -r .block | grep -c '^Codex reviews'; }
line()  { S --quota "$tmp/q.json" --digest | jq -r .block | grep '^Codex reviews'; }

q 0.9 0.8 null
check "a codex instance with room and on pace adds no line" 0 "$(codex)"
q 0.05 0.8 null
check "a 5 hour bucket under its floor pauses reviews until its reset" "Codex reviews: paused until 9pm, 5 hour floor" "$(line)"
q 0.9 0.02 null
check "a weekly bucket under its reserve pauses them until the weekly reset" "Codex reviews: paused until Nov 30, weekly floor" "$(line)"
q 0.9 0.1 1800302400
check "a weekly bucket behind pace (10% left, half the week to run) leaves large diffs only" "Codex reviews: large diffs only, behind pace" "$(line)"
q 0.2 0.8 null '{"floors": {"five_hour": 0.3}}'
check "an instance's own floor decides it" "Codex reviews: paused until 9pm, 5 hour floor" "$(line)"
q 0.05 0.8 null
jq '.providers.cx2 = .providers.cx' "$tmp/q.json" > "$tmp/q2.json" && mv "$tmp/q2.json" "$tmp/q.json"
check "two codex instances name no line, as review-check cannot choose between them" 0 "$(codex)"

q 0.05 0.8 null
jq '.providers.cx2 = (.providers.cx | .status = "unknown")' "$tmp/q.json" > "$tmp/q2.json" && mv "$tmp/q2.json" "$tmp/q.json"
check "a second codex instance that is unavailable leaves the available one, as review-check picks it" "Codex reviews: paused until 9pm, 5 hour floor" "$(line)"

q 0.05 0.8 null
check "the line follows the Quota lines and comes before Super agent on" "Quota cx: weekly 80%, 5 hour 5%|Codex reviews: paused until 9pm, 5 hour floor|Super agent on cx" \
  "$(S --quota "$tmp/q.json" --instance cx --digest | jq -r .block | grep -E '^(Quota|Codex reviews|Super agent)' | paste -sd'|')"
check "a plain run with the ledger's rows unchanged posts nothing for it" 'false ' "$(S --quota "$tmp/q.json" >/dev/null; S --quota "$tmp/q.json" | jq -r '"\(.changed) \(.block)"')"
q 0.9 0.8 null
check "and a state change alone, limited to not, posts none either" 'false ' "$(S --quota "$tmp/q.json" | jq -r '"\(.changed) \(.block)"')"
check "without --quota the block holds no such line" 0 "$(S --digest | jq -r .block | grep -c '^Codex reviews')"

finish
