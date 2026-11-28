#!/usr/bin/env bash
# super-agent's `launch` of a code raise, driven through its command line over the
# fake `t3` and `gh` (tests/super-agent-fake.sh): a raise the quota cannot afford
# asks, `--wanted yes` launches the raised rung on its own instance and records
# that rung's fallback reason, and `--wanted no` launches the size's rung.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
scope=--whole-repo
unlaunch=1 # each case reads one launch's answer; the launching entry is super-agent-launch-prerecord's

reset; issue 12 "Owner decides" ready-for-agent S
# a week half gone with 30% left: behind pace, so the raise is the owner's
export SA_NOW=1800000000
quota_with 0.3 ok $((SA_NOW + 302400))
out=$(L 12 --raise 1)
check "a raise the quota cannot afford asks, with the wanted tier and no argument object" '{"launch":false,"reason":"ask","wanted":"claude-opus-5-5","tier":"claude-sonnet-5-5","args":false}' \
  "$(jq -c '{launch, reason, wanted: .detail.wanted.model, tier: .detail.tier.model, args: has("args")}' <<<"$out")"
check "--wanted yes launches the wanted tier" '{"model":"claude-opus-5-5","effort":"medium"}' "$(L 12 --raise 1 --wanted yes | jq -c '{model: .args.modelSelection.model, effort: .args.modelSelection.options[0].value}')"
check "--wanted no launches the default tier" '{"model":"claude-sonnet-5-5","effort":"medium"}' "$(L 12 --raise 1 --wanted no | jq -c '{model: .args.modelSelection.model, effort: .args.modelSelection.options[0].value}')"
check "the ledger entry for it carries the tier launched" '{"model":"claude-opus-5-5","effort":"medium"}' "$(L 12 --raise 1 --wanted yes | jq -c '.record | {model, effort}')"
# the size's rung on claudeAgent, the raised Opus rung only on claudeB (behind): a yes launches on claudeB
jq -cn --argjson r $((SA_NOW + 302400)) '{providers: {
  claudeAgent: {driver: "claude", status: "available", auth: "ok", buckets: [{id: "week", window: "weekly", remaining: 0.9, resets_at: $r},
    {id: "week-opus", window: "weekly", remaining: 0, resets_at: $r}]},
  claudeB: {driver: "claude", status: "available", auth: "ok", buckets: [{id: "week", window: "weekly", remaining: 0.3, resets_at: $r}]}}}' > "$quota"
check "--wanted yes launches on the raised rung's own instance, and records it" 'claudeB claudeB claude-opus-5-5' \
  "$(L 12 --raise 1 --wanted yes | jq -r '"\(.args.modelSelection.instanceId) \(.record.instance_id) \(.args.modelSelection.model)"')"
# Codex behind as the raised rung's fallback: a yes records that rung's reason, not the size rung's
cp "$fleet" "$tmp/fleet.keep"
jq '.routes.code.M += [{driver: "codex", model: "gpt-x", effort: null}]' "$tmp/fleet.keep" > "$fleet"
jq --argjson r $((SA_NOW + 302400)) 'del(.providers.claudeB) | .providers.codexB = {driver: "codex", status: "available", auth: "ok", buckets: [{id: "week", window: "weekly", remaining: 0.3, resets_at: $r}]}' "$quota" > "$tmp/q.tmp" && mv "$tmp/q.tmp" "$quota"
check "and records the raised rung's fallback reason" 'codexB claude: claudeAgent weekly at 0' \
  "$(L 12 --raise 1 --wanted yes | jq -r '"\(.record.instance_id) \(.record.route_reason)"')"
mv "$tmp/fleet.keep" "$fleet"

finish
