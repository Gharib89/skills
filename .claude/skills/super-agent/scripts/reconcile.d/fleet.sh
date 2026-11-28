# The --fleet file check, sourced by `reconcile`: a fleet file it cannot read is refused
# before any write, not after.

# reconcile_fleet_check <fleet>: exit 2 (sa_tooling) unless `active_repos` is an array of
# strings and every `repos.<owner/name>.max_ships` is a whole number of 1 or more.
reconcile_fleet_check() {
  jq -e '((.active_repos // []) | type == "array" and all(type == "string"))' "$1" >/dev/null 2>&1 \
    || sa_tooling "$1: not JSON, or active_repos is not an array of strings"
  jq -e '[(.repos // {})[]? | .max_ships // 1 | type == "number" and . >= 1 and . == floor] | all' "$1" >/dev/null 2>&1 \
    || sa_tooling "$1: every repos.<owner/name>.max_ships must be a whole number of 1 or more"
}
