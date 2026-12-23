#!/usr/bin/env bash
# super-agent's `setup` and the fleet file's routes table: a first write holds
# the defaults, a re-run keeps the owner's table whole, and a table of another
# schema is replaced by the defaults and named in a warning.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/super-agent-setup-lib.sh
reset() {
  rm -f "$fleet" "$SA_FAKE/calls"
  sa_machine laptop 12 32768
  sa_provider claude 0 "$claude_ok"; sa_provider codex 0 "$codex_ok"; sa_provider agy 0 "$agy_ok"
  sa_environments '[]'; sa_github alice
}

# --- written once, an owner's kept, a stale one replaced by name ---------------
reset
S --name laptop --write >/dev/null
check "a first write holds the default routes table, schema 1" '1 codex gpt-6.2-sol agy' \
  "$(jq -r '.routes | "\(.schema) \(.review[0].driver) \(.review[0].model) \(.text[0].driver)"' "$fleet")"
check "its Claude rows name the current Opus and Sonnet, high effort on XL and design alone" \
  'XS claude-sonnet-5-6 medium,S claude-sonnet-5-6 medium,M claude-opus-5-6 medium,L claude-opus-5-6 medium,XL claude-opus-5-6 high,triage claude-opus-5-6 medium,review claude-opus-5-6 medium,design claude-opus-5-6 high' \
  "$(jq -r '.routes | [(.code | to_entries[]), ({triage, review, design} | to_entries[]) | .key as $k | .value[] | select(.driver == "claude") | "\($k) \(.model) \(.effort)"] | join(",")' "$fleet")"
check "every job kind has a row" 'code design research review schema text triage' "$(jq -r '.routes | keys | join(" ")' "$fleet")"
jq '.routes.triage = [{driver: "codex", model: "mine", effort: null}] | del(.routes.design)' "$fleet" > "$tmp/r.json" && mv "$tmp/r.json" "$fleet"
out=$(S --name laptop --write)
check "a re-run keeps the owner's table whole, defaults not merged back" '[{"driver":"codex","model":"mine","effort":null}] null' \
  "$(jq -r '"\(.routes.triage | tostring) \(.routes.design)"' "$fleet")"
check "and warns nothing about it" 0 "$(jq '[.warnings[] | select(startswith("routes:"))] | length' <<<"$out")"
jq '.routes.schema = 0' "$fleet" > "$tmp/r.json" && mv "$tmp/r.json" "$fleet"
out=$(S --name laptop --write)
check "a stale table is replaced by the defaults" '1 claude-opus-5-6' "$(jq -r '"\(.routes.schema) \(.routes.triage[0].model)"' "$fleet")"
check "and named in a warning" 'routes: the table'"'"'s schema is 0, not 1, so it was replaced by the defaults' "$(jq -r '.warnings[] | select(startswith("routes:"))' <<<"$out")"

finish
