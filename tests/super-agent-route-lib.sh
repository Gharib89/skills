#!/usr/bin/env bash
# Fixtures shared by the super-agent route and launch tests; `inst`, `quotas` and
# `routes_fleet` need $tmp from the sourcing test.
# shellcheck disable=SC2154,SC2034
# inst <id> <driver> <weekly|null> <auth> [extra json]: one provider entry of a `quota` answer
inst() {
  jq -cn --arg id "$1" --arg d "$2" --argjson w "$3" --arg a "$4" --argjson x "${5:-{\}}" '{($id): ({driver: $d, status: (if $w == null then "unknown" else "available" end),
    reason: null, auth: $a, auth_reason: (if $a == "failed" then "auth command exited 1" else null end),
    buckets: (if $w == null then [] else [{id: "week", window: "weekly", remaining: $w, resets: "x"}] end)} + $x)}'
}
quotas() { jq -cn --argjson p "$(jq -cs 'add' <<<"$*")" '{providers: $p}' > "$tmp/q.json"; }

# The routes table setup writes (setup.sh), for a fleet fixture.
sa_routes_default='{"schema": 1,
 "code": {"XS": [{"driver": "claude", "model": "claude-sonnet-5-5", "effort": "medium"}],
          "S": [{"driver": "claude", "model": "claude-sonnet-5-5", "effort": "medium"}],
          "M": [{"driver": "claude", "model": "claude-opus-5-5", "effort": "medium"}],
          "L": [{"driver": "claude", "model": "claude-opus-5-5", "effort": "high"}],
          "XL": [{"driver": "claude", "model": "claude-opus-5-5", "effort": "high"}]},
 "triage": [{"driver": "claude", "model": "claude-opus-5-5", "effort": "medium"}],
 "research": [{"driver": "claude", "model": "claude-fable-5-2", "effort": "medium"}, {"driver": "codex", "model": "gpt-6.2-astra", "effort": null}],
 "review": [{"driver": "codex", "model": "gpt-6.2-sol", "effort": null}, {"driver": "claude", "model": "claude-opus-5-5", "effort": "medium"}],
 "text": [{"driver": "agy", "model": "gemini-3.8-flash-medium", "effort": null}, {"driver": "codex", "model": "gpt-6-luna", "effort": "low"}, {"driver": "claude", "model": "claude-haiku-5-5", "effort": null}],
 "design": [{"driver": "claude", "model": "claude-opus-5-5", "effort": "high"}, {"driver": "codex", "model": "gpt-6.2-astra", "effort": null}]}'

# routes_fleet [<routes json>]: $tmp/fleet.json holding only a routes table, the default one when none is given
routes_fleet() { jq -n --argjson r "${1:-$sa_routes_default}" '{routes: $r}' > "$tmp/fleet.json"; }
