#!/usr/bin/env bash
# `route`'s quota floors per instance (#1392): a provider entry's own `floors`
# beat the read's, which beat the defaults (5 hour 0.1, weekly reserve 0.05),
# and the 5 hour floor applies to every driver that reads a 5 hour bucket, not
# only claude. Driven through the command line over saved `quota` output.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
R() { bash "$s/route.sh" --fleet "$tmp/fleet.json" "$@"; }
source tests/super-agent-route-lib.sh
routes_fleet
w() { jq -r '"\(.instance_id) \(.reason)"'; }
# b5 <5h remaining> <weekly remaining>: the buckets of a read
b5() { jq -cn --argjson s "$1" --argjson w "$2" '{buckets: [{id: "session", window: "5h", remaining: $s, resets: "x"}, {id: "week", window: "weekly", remaining: $w, resets: "x"}]}'; }
# fl <json>: a provider entry's own floors
fl() { jq -cn --argjson f "$1" '{floors: $f}'; }
# with <entry json> <entry json>: two buckets' worth of extras merged into one `inst` argument
both() { jq -cn --argjson a "$1" --argjson b "$2" '$a + $b'; }

quotas "$(inst a claude 0.9 ok "$(both "$(b5 0.3 0.9)" "$(fl '{"five_hour":0.5}')")")" "$(inst b claude 0.5 ok "$(b5 0.3 0.5)")"
res=$(R --job code --size S --quota "$tmp/q.json")
check "an instance's own 5 hour floor skips it where the same bucket passes the default on another" \
  "b the row's first entry (skipped: a 5 hour bucket under the 5 hour floor 0.5)" "$(w <<<"$res")"

quotas "$(inst a claude 0.9 ok "$(both "$(b5 0.3 0.9)" "$(fl '{"five_hour":0.05}')")")"; jq '. + {floors: {five_hour: 0.5}}' "$tmp/q.json" > "$tmp/q2.json"
check "an instance's own floor beats the read's, a lower one lets it through" a "$(R --job code --size S --quota "$tmp/q2.json" | jq -r .instance_id)"

quotas "$(inst a claude 0.04 ok "$(both "$(b5 0.9 0.04)" "$(fl '{"weekly_reserve":0.02}')")")" "$(inst b claude 0.04 ok "$(b5 0.9 0.04)")"
check "an instance's own weekly reserve replaces the default for it alone" a "$(R --job code --size S --quota "$tmp/q.json" | jq -r .instance_id)"

quotas "$(inst a claude 0.9 ok "$(both "$(b5 0.9 0.04)" "$(fl '{"weekly_reserve":0.5}')")")"
res=$(R --job code --size S --quota "$tmp/q.json")
check "a weekly reserve of its own names the value it skipped on" "null no instance can launch: a weekly under the weekly reserve 0.5" "$(w <<<"$res")"

# The 5 hour floor reaches a codex instance: the review row names codex first, claude second.
quotas "$(inst cx codex 0.9 ok "$(b5 0.05 0.9)")" "$(inst cl claude 0.9 ok "$(b5 0.9 0.9)")"
res=$(R --job review --quota "$tmp/q.json")
check "a codex instance under the default 5 hour floor is skipped: the claude entry wins" \
  "cl fallback: codex: cx 5 hour bucket under the 5 hour floor 0.1" "$(jq -r '"\(.instance_id) \(.reason | sub(" \\(skipped.*$"; ""))"' <<<"$res")"

quotas "$(inst cx codex 0.9 ok "$(both "$(b5 0.2 0.9)" "$(fl '{"five_hour":0.3,"weekly_reserve":0.1}')")")" "$(inst cl claude 0.9 ok "$(b5 0.9 0.9)")"
res=$(R --job review --quota "$tmp/q.json")
check "a codex instance under its own 0.3 floor skips a routing launch, the same read review-check declines on" cl "$(jq -r .instance_id <<<"$res")"
quotas "$(inst cx codex 0.9 ok "$(both "$(b5 0.35 0.9)" "$(fl '{"five_hour":0.3,"weekly_reserve":0.1}')")")" "$(inst cl claude 0.9 ok "$(b5 0.9 0.9)")"
check "and above that floor it routes to codex" cx "$(R --job review --quota "$tmp/q.json" | jq -r .instance_id)"

# Two 5 hour buckets on one instance: the one with the least left decides, as review-check reads it.
two5() { jq -cn '{buckets: [{id: "session", window: "5h", remaining: 0.9, resets: "x"}, {id: "session-2", window: "5h", remaining: 0.05, resets: "x"}, {id: "week", window: "weekly", remaining: 0.9, resets: "x"}]}'; }
quotas "$(inst a claude 0.9 ok "$(two5)")"
check "the 5 hour bucket with the least left is the one judged, not the first" "null no instance can launch: a 5 hour bucket under the 5 hour floor 0.1" "$(R --job code --size S --quota "$tmp/q.json" | w)"

quotas "$(inst a claude 0.9 ok "$(both "$(b5 0.9 0.9)" "$(fl '{"five_hour":2}')")")"
check_rc "an instance's floor above 1 is refused" 2 "$(R --job code --size S --quota "$tmp/q.json" >/dev/null 2>&1; echo $?)"

finish
