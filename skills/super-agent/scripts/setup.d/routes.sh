# shellcheck shell=bash
# shellcheck disable=SC2154  # existing, merged and rows are setup.sh's globals
# Sourced by setup.sh: the routes table.
#
# The fleet file's `routes` table (job kind to an ordered list of {driver, model,
# effort}, `code` keyed by size), which `route` picks from, is written with its
# defaults when the file has none. A re-run keeps the file's table, so the owner's
# edits survive, except one whose `schema` is not 1, which `route` refuses: it is
# replaced by the defaults and named in a warning. With --instances, a table model
# that no instance of its driver lists is named in a warning (a stale id after a
# model release). Setup writes no provider `models` or `route` key; a file that
# holds them keeps them. `route` does not read `models`, and skips an instance whose
# provider holds `route: false`.

# merge_routes: the table into $merged, with its warnings.
merge_routes() {
  # The routes table is the file's whole, or the defaults: a deep merge would mix an owner's
  # rows with default ones. One of another schema is what `route` refuses, so it is replaced.
  local routes_default stale w
  routes_default='{"schema": 1,
    "code": {"XS": [{"driver": "claude", "model": "claude-sonnet-5-6", "effort": "medium"}],
             "S": [{"driver": "claude", "model": "claude-sonnet-5-6", "effort": "medium"}],
             "M": [{"driver": "claude", "model": "claude-opus-5-6", "effort": "medium"}],
             "L": [{"driver": "claude", "model": "claude-opus-5-6", "effort": "medium"}],
             "XL": [{"driver": "claude", "model": "claude-opus-5-6", "effort": "high"}]},
    "triage": [{"driver": "claude", "model": "claude-opus-5-6", "effort": "medium"}],
    "research": [{"driver": "claude", "model": "claude-fable-5-2", "effort": "medium"}, {"driver": "codex", "model": "gpt-6.2-astra", "effort": null}],
    "review": [{"driver": "codex", "model": "gpt-6.2-sol", "effort": null}, {"driver": "claude", "model": "claude-opus-5-6", "effort": "medium"}],
    "text": [{"driver": "agy", "model": "gemini-3.8-flash-medium", "effort": null}, {"driver": "codex", "model": "gpt-6-luna", "effort": "low"}, {"driver": "claude", "model": "claude-haiku-5-5", "effort": null}],
    "design": [{"driver": "claude", "model": "claude-opus-5-6", "effort": "high"}, {"driver": "codex", "model": "gpt-6.2-astra", "effort": null}]}'
  stale=$(jq -r 'if .routes != null and (.routes | type != "object" or .schema != 1) then (.routes.schema? // "none" | tostring) else empty end' <<<"$existing")
  [ -z "$stale" ] || warn "routes: the table's schema is $stale, not 1, so it was replaced by the defaults"
  merged=$(jq -c --argjson d "$routes_default" 'if (.routes | type) == "object" and .routes.schema == 1 then . else .routes = $d end' <<<"$merged")
  # a table model no instance of its driver lists, one warning per driver and model
  while IFS= read -r w; do [ -z "$w" ] || warn "$w"; done < <(jq -r --argjson rows "$rows" "$driver_jq"'
    [.routes | to_entries[] | select(.key != "schema") | .key as $k
      | (if $k == "code" then (.value | to_entries[] | {kind: "code \(.key)", row: .value}) else {kind: $k, row: .value} end)
      | .kind as $kind | .row[]? | {kind: $kind, driver, model}] | group_by([.driver, .model])[]
    | .[0] as $e | [$rows[] | select(driver == $e.driver)] as $own
    | select($e.model != null and ($own | length) > 0 and (any($own[].models[]?.id; . == $e.model) | not))
    | "routes: \($e.model) (\(map(.kind) | join(", "))): no \($e.driver) instance lists it"' <<<"$merged")
}
