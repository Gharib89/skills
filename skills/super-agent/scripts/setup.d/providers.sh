# shellcheck shell=bash
# shellcheck disable=SC2154,SC2034  # the globals are setup.sh's: see below
# Sourced by setup.sh: the CLI-named providers it proposes and the file's provider
# keys it keeps or drops (see setup.sh). The functions read setup.sh's variables and
# write $existing, $facts, $proposed, $merged, $keys_before, $removed and $warnings.

# provider: <name> <quota command> <jq test that the output holds a quota>
probe_provider() {
  local p=$1 cmd test=$3
  cmd=$(jq -r --arg p "$p" --arg d "$2" '.providers[$p].quota_command // $d' <<<"$existing")
  run_quota "$cmd" "$test" "$p" '{}'
  facts=$(jq -c --arg p "$p" --arg s "$q_status" --argjson r "$q_reason" \
    '.providers[$p] = {status: $s, reason: $r}' <<<"$facts")
  proposed=$(jq -c --arg p "$p" --arg c "$cmd" '.providers[$p] = {driver: $p, quota_command: $c}' <<<"$proposed")
}
listed() { jq -e --arg d "$1" "$driver_jq"' any(.[]; driver == $d)' <<<"$all_rows" >/dev/null; } # <driver>: a T3 row has it
held() { # <driver>: the file holds an entry of it keyed by a T3 instance id, not its own name
  jq -e --arg d "$1" '(.providers // {}) | to_entries | any(.key != $d and (.value | objects | .driver) == $d)' <<<"$existing" >/dev/null
}
# the CLI-named providers, for each driver no T3 row lists, enabled or not: one T3
# lists only disabled is the owner's off switch, so its CLI key is not proposed either.
# Nor is one whose driver the file already holds under a T3 instance id (#1575): the
# CLI key would sit beside it, and route would launch on an instance T3 lacks.
cli_providers() {
  listed claude || held claude || probe_provider claude "$claude_cmd" "$claude_test"
  listed codex || held codex || probe_provider codex "$codex_cmd" "$codex_test"
  probe_provider agy "$agy_cmd" "$agy_test"
}
# A legacy CLI-named claude or codex key gives way to the T3 rows of its driver, enabled
# or disabled: route would otherwise launch on an instance T3 lacks or switched off.
drop_legacy_keys() {
  local d
  keys_before=$(jq -c '(.providers // {}) | keys' <<<"$existing")
  for d in claude codex; do
    listed "$d" && ! jq -e --arg d "$d" 'any(.[]; .providerInstanceId == $d)' <<<"$rows" >/dev/null \
      && existing=$(jq -c --arg d "$d" 'del(.providers[$d])' <<<"$existing")
  done
  [ -z "$instances_file" ] || drop_stale_instances
  removed=$(jq -cn --argjson b "$keys_before" --argjson e "$existing" '$b - ($e.providers // {} | keys)')
}
# With no instance rows (no --instances, or an answer with none), setup cannot tell
# which providers T3 has, so a file that holds providers keeps exactly its keys
# (#1575), probed facts on them refreshed: a key added here is one route may launch on.
# keys_before is drop_legacy_keys' snapshot of the file's keys; with no rows it
# dropped none, so $existing still holds exactly those keys.
keep_file_keys() {
  [ "$(jq 'length' <<<"$all_rows")" -eq 0 ] && [ "$(jq '.providers // {} | length' <<<"$existing")" -gt 0 ] || return 0
  merged=$(jq -c --argjson k "$keys_before" '.providers |= with_entries(select(.key | IN($k[])))' <<<"$merged")
  warn "provider keys kept as the file holds them: no instance list was given (pass --instances with the orchestrator_capabilities answer)"
}
