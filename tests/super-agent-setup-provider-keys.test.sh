#!/usr/bin/env bash
# super-agent's `setup` keeps the fleet file's provider keys when it has no
# instance answer (#1575): no --instances, or an answer with zero rows, adds and
# drops no key and warns; a CLI-named claude or codex key never joins an entry of
# that driver keyed by a T3 instance id; a first setup still proposes the CLIs.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/super-agent-setup-lib.sh
reset() { # the file holds claudeAgent (driver claude), codex and agy, as the owner left it
  rm -f "$fleet" "$SA_FAKE/calls" "$SA_FAKE/environments.json" "$SA_FAKE/gh-auth.json"
  sa_machine laptop 12 32768
  sa_provider claude 0 "$claude_ok"; sa_provider codex 0 "$codex_ok"; sa_provider agy 0 "$agy_ok"
  sa_github alice
  sa_instances "$tmp/inst.json" claudeAgent:claudeAgent codex:codex
  S --write --name laptop --instances "$tmp/inst.json" >/dev/null
}
keys() { jq -r '.providers | keys | join(" ")' "$fleet"; }
kept() { jq '[.warnings[] | select(contains("provider keys kept"))] | length'; }

reset
check "the fixture file holds the three keys" 'agy claudeAgent codex' "$(keys)"
out=$(S --write --name laptop)
check "a run with no --instances adds no claude key beside claudeAgent, and keeps the key set" 'agy claudeAgent codex' "$(keys)"
check "and warns that the provider keys were kept" 1 "$(kept <<<"$out")"

reset
sa_instances "$tmp/inst-zero.json"
out=$(S --write --name laptop --instances "$tmp/inst-zero.json")
check "an instance answer with zero rows leaves the key set unchanged" 'agy claudeAgent codex []' "$(keys) $(jq -c .removed <<<"$out")"
check "and warns" 1 "$(kept <<<"$out")"

reset
sa_instances "$tmp/inst-noclaude.json" claudeAgent:claudeAgent
out=$(S --write --name laptop --instances "$tmp/inst-noclaude.json")
check "an answer whose rows lack claude never yields a claude key, and warns nothing about kept keys" 'false 0' \
  "$(jq -c '.fleet.providers | has("claude")' <<<"$out") $(kept <<<"$out")"

reset
sa_instances "$tmp/inst-cx.json" codex:codex
check "nor does one listing no claude driver while the file holds a claude instance" false \
  "$(S --write --name laptop --instances "$tmp/inst-cx.json" | jq -c '.fleet.providers | has("claude")')"

reset
rm -f "$fleet"
out=$(P --name laptop)
check "a first setup with no file still proposes the CLI providers, with no warning" 'agy claude codex 0' \
  "$(jq -r '.fleet.providers | keys | join(" ")' <<<"$out") $(kept <<<"$out")"

finish
