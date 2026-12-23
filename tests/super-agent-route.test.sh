#!/usr/bin/env bash
# super-agent's `route`, driven through its command line over a saved `quota`
# read and a fleet file's routes table: a job kind routes to its row's first entry
# unless that entry is behind pace while a later one is ahead, `text` spends where
# the most pace is left, an instance with no quota read is the owner's to name,
# and a missing or stale table fails by name. The raise is in
# super-agent-route-raise.test.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
source tests/super-agent-route-lib.sh
now=1800000000
R() { SA_NOW=$now bash "$s/route.sh" "$@" --fleet "$tmp/fleet.json" --quota "$tmp/q.json"; }
pick() { jq -r '"\(.instance_id) \(.model) \(.options | tostring)"'; }
routes_fleet

# --- the contract every script keeps -----------------------------------------------
out=$(bash "$s/route.sh" --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage line" "usage: route" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
check "--help writes nothing on stderr" "" "$(cat "$tmp/err")"
usage=$(sed -n 1p <<<"$out")
quotas "$(inst claudeAgent claude 0.9 ok)"
refused() { # <case> <args>...: a malformed call exits 2
  local c=$1; shift
  bash "$s/route.sh" "$@" >/dev/null 2>&1; check_rc "$c exits 2" 2 "$?"
}
F=(--fleet "$tmp/fleet.json" --quota "$tmp/q.json")
refused "an unknown flag" --job triage --bogus "${F[@]}"
refused "the retired --claude flag" --job text --claude "${F[@]}"
refused "no quota" --job triage --fleet "$tmp/fleet.json"
refused "no fleet" --job triage --quota "$tmp/q.json"
refused "no job" "${F[@]}"
refused "a job that is no job kind" --job poem "${F[@]}"
refused "code with no size" --job code "${F[@]}"
refused "a size that is not a label" --job code --size XXL "${F[@]}"
refused "a size on a job that is not code" --job triage --size S "${F[@]}"
refused "a raise on a job that is not code" --job research --raise 1 "${F[@]}"
refused "a raise that is not a number" --job code --size S --raise x "${F[@]}"
refused "a quota file that is missing" --job triage --fleet "$tmp/fleet.json" --quota "$tmp/none.json"
check "a bad call answers the usage line" "$usage" "$(bash "$s/route.sh" --bogus 2>/dev/null | jq -r .error)"
printf 'not json\n' > "$tmp/bad.json"
check_rc "quota output that is not JSON exits 2" 2 "$(bash "$s/route.sh" --job triage --fleet "$tmp/fleet.json" --quota "$tmp/bad.json" >/dev/null 2>&1; echo $?)"

# --- a quota file of the wrong shape is refused by name, never routed on ---------------------------
echo '{"providers":[]}' > "$tmp/shape.json"
out=$(bash "$s/route.sh" --job code --size S --raise 1 --fleet "$tmp/fleet.json" --quota "$tmp/shape.json" 2>/dev/null); rc=$?
check_rc "providers that are not an object exit 2" 2 "$rc"
check "and name the file and field" "$tmp/shape.json: providers must be an object" "$(jq -r .error <<<"$out")"
echo '{"providers":{"claude":{"buckets":[{"id":"week","window":"weekly","remaining":"0.1"}]}}}' > "$tmp/shape.json"
out=$(bash "$s/route.sh" --job code --size S --raise 1 --fleet "$tmp/fleet.json" --quota "$tmp/shape.json" 2>/dev/null); rc=$?
check_rc "a remaining that is a string exits 2, not an unasked raise" 2 "$rc"
check "and says which field" "$tmp/shape.json: every bucket's remaining must be a number" "$(jq -r .error <<<"$out")"

# --- a missing or stale routes table, or a missing row, fails by name -----------------------------
table_err() { R "$@" 2>/dev/null | jq -r .error; }
echo '{}' > "$tmp/fleet.json"
check_rc "a fleet with no routes table exits 2" 2 "$(R --job triage >/dev/null 2>&1; echo $?)"
check "and says to run setup" "$tmp/fleet.json: no routes table: run setup" "$(table_err --job triage)"
routes_fleet "$(jq -c '.schema = 0' <<<"$sa_routes_default")"
check "a stale table names its schema" "$tmp/fleet.json: stale routes table (schema 0, want 1): run setup" "$(table_err --job triage)"
routes_fleet "$(jq -c 'del(.review)' <<<"$sa_routes_default")"
check "a missing kind row is named" "$tmp/fleet.json: routes table has no review row: run setup" "$(table_err --job review)"
routes_fleet "$(jq -c 'del(.code.XL)' <<<"$sa_routes_default")"
check "a missing code size is named, whichever size is asked" "$tmp/fleet.json: routes table has no code XL row: run setup" "$(table_err --job code --size S)"
routes_fleet

# --- each job kind routes to its row's first entry when it is on or ahead of pace -----------------------
quotas "$(inst claudeAgent claude 0.9 ok)" "$(inst codex codex 0.9 ok)" "$(inst agy agy 0.9 ok "$(bk "$(wk gemini-weekly 0.9 null 'Gemini Models')")")"
check "code XS: Sonnet medium" 'claudeAgent claude-sonnet-5-6 [{"id":"effort","value":"medium"}]' "$(R --job code --size XS | pick)"
check "code S: Sonnet medium" 'claudeAgent claude-sonnet-5-6 [{"id":"effort","value":"medium"}]' "$(R --job code --size S | pick)"
check "code M: Opus medium" 'claudeAgent claude-opus-5-6 [{"id":"effort","value":"medium"}]' "$(R --job code --size M | pick)"
check "code L: Opus medium" 'claudeAgent claude-opus-5-6 [{"id":"effort","value":"medium"}]' "$(R --job code --size L | pick)"
check "code XL: Opus high" 'claudeAgent claude-opus-5-6 [{"id":"effort","value":"high"}]' "$(R --job code --size XL | pick)"
check "triage: Opus medium" 'claudeAgent claude-opus-5-6 [{"id":"effort","value":"medium"}]' "$(R --job triage | pick)"
check "research: Fable medium" 'claudeAgent claude-fable-5-2 [{"id":"effort","value":"medium"}]' "$(R --job research | pick)"
check "review: Codex, its own default effort" 'codex gpt-6.2-sol null' "$(R --job review | pick)"
check "design: Opus high" 'claudeAgent claude-opus-5-6 [{"id":"effort","value":"high"}]' "$(R --job design | pick)"
check "text, every candidate on pace: the table's first" 'agy gemini-3.8-flash-medium null' "$(R --job text | pick)"
res=$(R --job triage)
check "a first-entry pick: on pace, no fallback, the tiers all the pick" '{"job":"triage","size":null,"raise":null,"pace":"on","fallback":null,"ask":false,"driver":"claude","tier":{"model":"claude-opus-5-6","effort":"medium"},"default":{"model":"claude-opus-5-6","effort":"medium"},"wanted":{"model":"claude-opus-5-6","effort":"medium"}}' \
  "$(jq -c '{job, size, raise, pace, fallback, ask, driver, tier, default, wanted}' <<<"$res")"
quotas "$(inst codex codex 0.6 ok "$(bk "$(wk week 0.6 0.5)")")" "$(inst claudeAgent claude 0.99 ok "$(bk "$(wk week 0.99 0.5)")")"
res=$(R --job review)
check "a first entry ahead of pace keeps the job, however far ahead a later one is" 'codex ahead null' "$(jq -r '"\(.instance_id) \(.pace) \(.fallback)"' <<<"$res")"
check "the bucket names the instance, id, remaining and reset" "{\"provider\":\"codex\",\"id\":\"week\",\"remaining\":0.6,\"resets_at\":$((now + 302400))}" "$(jq -c .bucket <<<"$res")"

# --- a first entry behind pace gives way to a later ahead one, not to one also behind ------------------
quotas "$(inst claudeAgent claude 0.3 ok "$(bk "$(wk week 0.3 0.5)")")" "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")"
res=$(R --job research)
check "behind pace gives way to a later entry ahead" 'codex gpt-6.2-astra null' "$(pick <<<"$res")"
check "and the fallback says why" 'claudeAgent behind pace: codex ahead' "$(jq -r .fallback <<<"$res")"
check "the pick's pace is ahead" ahead "$(jq -r .pace <<<"$res")"
quotas "$(inst claudeAgent claude 0.3 ok "$(bk "$(wk week 0.3 0.5)")")" "$(inst codex codex 0.2 ok "$(bk "$(wk week 0.2 0.5)")")"
res=$(R --job research)
check "a later entry also behind does not take it" 'claudeAgent behind null' "$(jq -r '"\(.instance_id) \(.pace) \(.fallback)"' <<<"$res")"
quotas "$(inst claudeAgent claude 0.9 failed)" "$(inst codex codex 0.2 ok "$(bk "$(wk week 0.2 0.5)")")"
res=$(R --job research)
check "a first entry that cannot launch falls back, behind pace or not" codex "$(jq -r .instance_id <<<"$res")"
check "the fallback names the skip" 'claude: claudeAgent auth failed' "$(jq -r .fallback <<<"$res")"
quotas "$(inst codex codex 0.9 ok)"
check "a first entry with no instance at all says so" 'claude: no instance in the quota read' "$(R --job research | jq -r .fallback)"

# --- a bucket with no readable reset is on pace; a pick is paced on the bucket its model draws from ----------
quotas "$(inst claudeAgent claude 0.1 ok "$(bk "$(wk week 0.1 null)")")" "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")"
res=$(R --job research)
check "a null reset counts as on pace: the first entry keeps the job" 'claudeAgent on null' "$(jq -r '"\(.instance_id) \(.pace) \(.fallback)"' <<<"$res")"
two='{"schema": 1, "code": {"XS": [{"driver": "claude", "model": "claude-sonnet-5-6", "effort": "medium"}, {"driver": "codex", "model": "gpt-x", "effort": null}],
  "S": [{"driver": "claude", "model": "claude-sonnet-5-6", "effort": "medium"}, {"driver": "codex", "model": "gpt-x", "effort": null}],
  "M": [{"driver": "claude", "model": "claude-opus-5-6", "effort": "medium"}, {"driver": "codex", "model": "gpt-x", "effort": null}],
  "L": [{"driver": "claude", "model": "claude-opus-5-6", "effort": "high"}], "XL": [{"driver": "claude", "model": "claude-opus-5-6", "effort": "high"}]},
  "triage": [{"driver": "claude", "model": "m", "effort": null}], "research": [{"driver": "claude", "model": "m", "effort": null}],
  "review": [{"driver": "claude", "model": "m", "effort": null}], "text": [{"driver": "claude", "model": "m", "effort": null}],
  "design": [{"driver": "claude", "model": "m", "effort": null}]}'
routes_fleet "$two"
quotas "$(inst claudeAgent claude 0.9 ok "$(bk "$(wk week 0.9 0.5)" "$(wk week-sonnet 0.2 0.5)")")" "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")"
res=$(R --job code --size S)
check "a Sonnet pick is paced on Claude's Sonnet bucket: behind, so Codex ahead takes it" 'codex claudeAgent behind pace: codex ahead' "$(jq -r '"\(.instance_id) \(.fallback)"' <<<"$res")"
res=$(R --job code --size M)
check "an Opus pick on the all-models week, ahead: Claude keeps it" 'claudeAgent week ahead' "$(jq -r '"\(.instance_id) \(.bucket.id) \(.pace)"' <<<"$res")"
check "--model is paced on its own bucket: Sonnet on the Opus row reads week-sonnet, behind" 'claudeAgent week-sonnet behind' \
  "$(R --job code --size M --model claude-sonnet-5-6 | jq -r '"\(.instance_id) \(.bucket.id) \(.pace)"')"
quotas "$(inst claudeAgent claude 0 ok "$(bk "$(wk week 0 0.5)" "$(wk week-sonnet 0.9 0.5)")")" "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")"
check "a Sonnet pick is skipped when the all-models week is at 0, which bounds every model" 'codex claude: claudeAgent weekly at 0' "$(R --job code --size S | jq -r '"\(.instance_id) \(.fallback)"')"
routes_fleet
quotas "$(inst agy agy 0.9 ok "$(bk "$(wk gemini-weekly 0.2 0.5 'Gemini Models')" "$(wk 3p-weekly 0.99 0.5 'Claude and GPT models')")")"
check "an agy Gemini model draws on its Gemini group" 'gemini-weekly behind' "$(R --job text | jq -r '"\(.bucket.id) \(.pace)"')"

# --- text ignores the table's order: the candidate furthest ahead of pace wins --------------------------
quotas "$(inst agy agy 0.9 ok "$(bk "$(wk gemini-weekly 0.6 0.5 'Gemini Models')" "$(wk 3p-weekly 0.99 0.5 'Claude and GPT models')")")" \
  "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")" "$(inst claudeAgent claude 0.7 ok "$(bk "$(wk week 0.7 0.5)")")"
res=$(R --job text)
check "the furthest ahead wins, wherever it sits in the row" 'codex gpt-6-luna [{"id":"reasoningEffort","value":"low"}]' "$(pick <<<"$res")"
check "and the fallback says so" 'codex furthest ahead of pace' "$(jq -r .fallback <<<"$res")"
quotas "$(inst agy agy 0.9 ok "$(bk "$(wk gemini-weekly 0.95 0.5 'Gemini Models')")")" "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")"
check "the first entry furthest ahead keeps it, no fallback" 'agy null' "$(R --job text | jq -r '"\(.instance_id) \(.fallback)"')"

# --- an instance with no quota read is never automatic, and is used when the owner names it --------------
quotas "$(inst claudeAgent claude 0.9 failed)" "$(inst grok grok null ok)" "$(inst cursor cursor null ok)" "$(inst antigravity antigravity null ok)"
res=$(R --job triage)
check "grok, cursor and antigravity are never automatic: no instance" 'null no instance can launch: claudeAgent auth failed' "$(jq -r '"\(.instance_id) \(.reason)"' <<<"$res")"
quotas "$(inst claudeAgent claude 0.9 ok)" "$(inst grok grok null ok)"
res=$(R --job triage --instance grok)
check "named, grok launches on its own default model" 'grok null null owner named the instance' "$(jq -r '"\(.instance_id) \(.model) \(.options) \(.reason)"' <<<"$res")"
check "named with a model, it launches on that model" 'grok grok-4.7' "$(R --job triage --instance grok --model grok-4.7 | jq -r '"\(.instance_id) \(.model)"')"
check "a named Claude instance takes its driver's entry in the row" 'claudeAgent claude-opus-5-6 [{"id":"effort","value":"medium"}]' "$(R --job code --size M --instance claudeAgent | pick)"
check "a named instance the quota read lacks is a null instance with the reason" 'null no instance can launch: nope is not an instance in the quota read' \
  "$(R --job triage --instance nope | jq -r '"\(.instance_id) \(.reason)"')"
quotas "$(inst claudeAgent claude 0.9 ok)" "$(inst grok grok null failed)"
check "a named instance that is disqualified is a null instance, the reason saying so" 'null no instance can launch: grok auth failed' \
  "$(R --job triage --instance grok | jq -r '"\(.instance_id) \(.reason)"')"

# --- no candidate is a need, not a last resort --------------------------------------------------------------
quotas "$(inst claudeAgent claude 0.9 failed)" "$(inst codex codex 0 ok)" "$(inst grok grok null ok)"
res=$(R --job review); rc=$?
check_rc "no candidate still answers, exit 0" 0 "$rc"
check "with a null instance, every skip named" 'null no instance can launch: claudeAgent auth failed, codex weekly at 0' "$(jq -r '"\(.instance_id) \(.reason)"' <<<"$res")"
check "and the row's first entry as the tier, no pace" '{"model":"gpt-6.2-sol","effort":null} null null' "$(jq -r '"\(.tier | tostring) \(.pace) \(.bucket)"' <<<"$res")"
quotas "$(inst codex codex 0.9 ok)"
check "a row with no instance of its drivers says so" 'no instance can launch: no instance of claude in the quota read' "$(R --job triage | jq -r .reason)"

# --- the owner naming a model, options per driver ---------------------------------------------------------
quotas "$(inst claudeAgent claude 0.9 ok)"
check "--model alone overrides the picked entry's model" 'claudeAgent claude-x claude-x medium' "$(R --job triage --model claude-x | jq -r '"\(.instance_id) \(.model) \(.tier.model) \(.tier.effort)"')"
quotas "$(inst claudeAgent claude 0.9 ok "$(bk "$(wk week 0.9 0.5)")")" "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")"
check "--model alone stays on a driver serving it: a Claude model on the Codex-first review row goes to Claude" 'claudeAgent claude-opus-5-6' \
  "$(R --job review --model claude-opus-5-6 | jq -r '"\(.instance_id) \(.model)"')"
quotas "$(inst claudeAgent claude 0.9 ok)"
pi_t=$(jq -c '.triage = [{driver: "pi", model: "antigravity/claude-opus-4-6", effort: "high"}]' <<<"$sa_routes_default")
routes_fleet "$pi_t"
quotas "$(inst pi pi 0.9 ok "$(bk "$(wk gemini-weekly 0.1 null 'Gemini Models')" "$(wk 3p-weekly 0.8 null 'Claude and GPT models')")")"
res=$(R --job triage)
check "a Pi entry thinks at its effort, on its Claude group" 'pi antigravity/claude-opus-4-6 [{"id":"thinking","value":"high"}] 3p-weekly' "$(jq -r '"\(.instance_id) \(.model) \(.options | tostring) \(.bucket.id)"' <<<"$res")"
routes_fleet

# --- the skips: weekly at 0, a tie by instance id, an old file keyed claude, the owner's go ---------------------
quotas "$(inst claudeAgent claude 0 ok)" "$(inst claudeAgent_b claude 0.2 ok)"
check "an instance at 0 weekly is skipped" claudeAgent_b "$(R --job triage | jq -r .instance_id)"
quotas "$(inst b claude 0.5 ok)" "$(inst a claude 0.5 ok)"
check "a tie in weekly headroom goes to the first id" a "$(R --job triage | jq -r .instance_id)"
quotas "$(inst claudeAgent claude 0.5 unknown)" "$(inst claudeAgent_b claude 0.1 ok)"
check "an unknown auth is no reason to skip" claudeAgent "$(R --job triage | jq -r .instance_id)"
quotas "$(inst claudeAgent claude null ok)" "$(inst claudeAgent_b claude 0.1 ok)"
check "a measured bucket beats an unmeasured one, both on pace" claudeAgent_b "$(R --job triage | jq -r .instance_id)"
jq -cn '{providers: {claude: {status: "available", buckets: [{id: "week", window: "weekly", remaining: 0.9}]}}}' > "$tmp/q.json"
check "an old file keyed claude routes on the instance claude" 'claude claude-opus-5-6' "$(R --job triage | jq -r '"\(.instance_id) \(.model)"')"
quotas "$(inst a claude 0.02 ok)"
res=$(R --job triage --owner-go)
check "the owner's go lets a reserve skip through when nothing passes" 'a true' "$(jq -r '"\(.instance_id) \(.owner_go)"' <<<"$res")"

# --- a fleet file whose providers are of the wrong shape is refused by name ---------------------
jq -n --argjson r "$sa_routes_default" '{routes: $r, providers: "x"}' > "$tmp/fleet.json"
out=$(R --job triage 2>/dev/null); rc=$?
check_rc "fleet providers that are not an object exit 2" 2 "$rc"
check "and are named" "$tmp/fleet.json: providers must be an object" "$(jq -r .error <<<"$out")"
jq -n --argjson r "$sa_routes_default" '{routes: $r, providers: {a: {route: "false"}}}' > "$tmp/fleet.json"
out=$(R --job triage 2>/dev/null); rc=$?
check_rc "a route key that is not a boolean exits 2" 2 "$rc"
check "and is named" "$tmp/fleet.json: every provider's route must be true or false" "$(jq -r .error <<<"$out")"

# --- a provider the owner set `route: false` in the fleet file is never route's own pick ----------
jq -n --argjson r "$sa_routes_default" '{routes: $r, providers: {a: {driver: "claude", route: false}, b: {driver: "claude", route: true}}}' > "$tmp/fleet.json"
quotas "$(inst b claude 0.5 ok)" "$(inst a claude 0.5 ok)"
check "a tie whose first id is route false goes to the other seat" b "$(R --job triage | jq -r .instance_id)"
check "so does --model" b "$(R --job triage --model claude-x | jq -r .instance_id)"
check "and a raise" "b b" "$(R --job code --size S --raise 2 | jq -r '"\(.instance_id) \(.wanted_instance_id)"')"
quotas "$(inst a claude 0.5 ok)"
res=$(R --job triage)
check "with no seat left, no instance, the reason naming the skip" "null no instance can launch: a route false" "$(jq -r '"\(.instance_id) \(.reason)"' <<<"$res")"
check "the owner's go does not lift it" null "$(R --job triage --owner-go | jq -r .instance_id)"
check "the owner naming the seat still launches on it" "a owner named the instance" "$(R --job triage --instance a | jq -r '"\(.instance_id) \(.reason)"')"

# --- an instance the fleet file's providers lack is never launched on, even from a stale quota read (#1575) ---
jq -n --argjson r "$sa_routes_default" '{routes: $r, providers: {claudeAgent: {driver: "claude"}}}' > "$tmp/fleet.json"
quotas "$(inst claude claude 0.9 ok)" "$(inst claudeAgent claude 0.5 ok)"
check "a quota-read instance the fleet lacks is skipped for the one it holds" claudeAgent "$(R --job code --size M | jq -r .instance_id)"
res=$(R --job code --size M --instance claude)
check "naming it is refused, the reason saying the fleet file lacks it" "null no instance can launch: claude not in the fleet file's providers" \
  "$(jq -r '"\(.instance_id) \(.reason)"' <<<"$res")"
routes_fleet

finish
