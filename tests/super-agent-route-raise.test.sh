#!/usr/bin/env bash
# super-agent's `route` raise, driven through its command line: a code raise climbs
# the distinct code rows, asks only when its rung is behind pace with none of its
# instances ahead, names the raised rung's own instance, and launches either
# rung, unasked, when the other has no candidate.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
now=1800000000
source tests/super-agent-route-lib.sh
R() { SA_NOW=$now bash "$s/route.sh" "$@" --fleet "$tmp/fleet.json" --quota "$tmp/q.json"; }
routes_fleet

# --- a raise climbs the distinct code rows, and asks only when its rung is behind pace -------------------------
quotas "$(inst claudeAgent claude 0.9 ok)"
tier() { jq -r '"\(.tier.model) \(.tier.effort) ask=\(.ask)"'; }
check "a raise of 1 takes S past the equal XS and S rows to M" "claude-opus-5-6 medium ask=false" "$(R --job code --size S --raise 1 | tier)"
check "a raise of 2 takes S to Opus high" "claude-opus-5-6 high ask=false" "$(R --job code --size S --raise 2 | tier)"
check "a raise of 1 takes M to Opus high" "claude-opus-5-6 high ask=false" "$(R --job code --size M --raise 1 | tier)"
check "a raise of 1 takes L past the equal M and L rows to Opus high" "claude-opus-5-6 high ask=false" "$(R --job code --size L --raise 1 | tier)"
check "a raise past the top stays there" "claude-opus-5-6 high ask=false" "$(R --job code --size XL --raise 3 | tier)"
check "the size and raise are echoed with the default and wanted rungs" '{"size":"S","raise":1,"default":{"model":"claude-sonnet-5-6","effort":"medium"},"wanted":{"model":"claude-opus-5-6","effort":"medium"}}' \
  "$(R --job code --size S --raise 1 | jq -c '{size, raise, default, wanted}')"
quotas "$(inst claudeAgent claude 0.3 ok "$(bk "$(wk week 0.3 0.5)")")"
res=$(R --job code --size S --raise 1)
check "a wanted rung behind pace with none ahead asks, the default launching meanwhile" "claude-sonnet-5-6 medium ask=true" "$(tier <<<"$res")"
check "the answer names what to send on the owner's yes" 'claude-opus-5-6 [{"id":"effort","value":"medium"}] claude-sonnet-5-6' \
  "$(jq -r '"\(.wanted_model) \(.wanted_options | tostring) \(.model)"' <<<"$res")"
check "at the default rung behind pace: no ask" "claude-sonnet-5-6 medium ask=false" "$(R --job code --size S | tier)"
quotas "$(inst claudeAgent claude 0.3 ok "$(bk "$(wk week 0.3 0.2)")")"
check "a wanted rung ahead of pace raises unasked" "claude-opus-5-6 medium ask=false" "$(R --job code --size S --raise 1 | tier)"
quotas "$(inst claudeAgent claude 0.3 ok "$(bk "$(wk week 0.3 null)")")"
check "a wanted rung on pace (no reset) raises unasked" "claude-opus-5-6 medium ask=false" "$(R --job code --size S --raise 1 | tier)"
quotas "$(inst a claude 0.45 ok "$(bk "$(wk week 0.45 0.9)")")" "$(inst b claude 0.4 ok "$(bk "$(wk week 0.4 0.2)")")"
check "an ahead candidate of the rung is picked, no ask" "b ask=false" "$(R --job code --size S --raise 1 | jq -r '"\(.instance_id) ask=\(.ask)"')"
quotas "$(inst a claude 0.9 ok "$(bk "$(wk week 0.9 0.5)" "$(wk week-opus 0 0.5)")")" "$(inst b claude 0.3 ok "$(bk "$(wk week 0.3 0.5)")")"
check "an ask names the raised rung's own instance beside the size's" "a b claude-opus-5-6 ask=true" \
  "$(R --job code --size S --raise 1 | jq -r '"\(.instance_id) \(.wanted_instance_id) \(.wanted_model) ask=\(.ask)"')"
quotas "$(inst a claude 0.9 ok "$(bk "$(wk week 0.9 0.5)" "$(wk week-opus 0.01 0.5)")")"
res=$(R --job code --size S --raise 1)
check "a raised rung with no candidate launches the size's rung, unasked" "a claude-sonnet-5-6 ask=false null" "$(jq -r '"\(.instance_id) \(.model) ask=\(.ask) \(.wanted_instance_id)"' <<<"$res")"
check "its reason names the raise's skips" "the raised rung has no instance that can launch (a weekly under the weekly reserve 0.05): the size's rung launches" "$(jq -r .reason <<<"$res")"
quotas "$(inst a claude 0.3 ok "$(bk "$(wk week 0.3 0.5)" "$(wk week-sonnet 0 0.5)")")"
res=$(R --job code --size S --raise 1)
check "a size rung with no candidate asks nothing: the raised rung launches, behind" "a claude-opus-5-6 ask=false behind" \
  "$(jq -r '"\(.instance_id) \(.model) ask=\(.ask) \(.pace)"' <<<"$res")"
check "its reason names the size rung's skips" "the size's rung has no instance that can launch (a weekly at 0): the raised rung launches" "$(jq -r .reason <<<"$res")"

finish
