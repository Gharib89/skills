#!/usr/bin/env bash
# Fixtures shared by the super-agent route and launch tests; `inst`, `quotas` and
# `routes_fleet` need $tmp from the sourcing test, and `wk` its $now.
# shellcheck disable=SC2154,SC2034
# inst <id> <driver> <weekly|null> <auth> [extra json]: one provider entry of a `quota` answer
inst() {
  jq -cn --arg id "$1" --arg d "$2" --argjson w "$3" --arg a "$4" --argjson x "${5:-{\}}" '{($id): ({driver: $d, status: (if $w == null then "unknown" else "available" end),
    reason: null, auth: $a, auth_reason: (if $a == "failed" then "auth command exited 1" else null end),
    buckets: (if $w == null then [] else [{id: "week", window: "weekly", remaining: $w, resets: "x"}] end)} + $x)}'
}
quotas() { jq -cn --argjson p "$(jq -cs 'add' <<<"$*")" '{providers: $p}' > "$tmp/q.json"; }

# The routes table setup writes, read from the piece that writes it so the two cannot drift.
sa_routes_default=$(existing='{}' merged='{}' rows='[]' driver_jq='def driver: .driver;'
  source skills/super-agent/scripts/setup.d/routes.sh && merge_routes && jq -ce .routes <<<"$merged") || exit 2

# routes_fleet [<routes json>]: $tmp/fleet.json holding only a routes table, the default one when none is given
routes_fleet() { jq -n --argjson r "${1:-$sa_routes_default}" '{routes: $r}' > "$tmp/fleet.json"; }
# wk <id> <remaining> <weeks to reset|null> [<group>]: one weekly bucket
wk() {
  jq -cn --arg id "$1" --argjson r "$2" --argjson w "$3" --arg g "${4:-}" --argjson now "$now" \
    '{id: $id, window: "weekly", remaining: $r, resets: "x", resets_at: (if $w == null then null else $now + ($w * 604800 | floor) end)} + (if $g == "" then {} else {group: $g} end)'
}
bk() { jq -cn '{buckets: $ARGS.positional | map(fromjson)}' --args "$@"; }
