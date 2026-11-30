#!/usr/bin/env bash
# super-agent's `setup --instances`, driven through its command line over fake
# probes on PATH (tests/super-agent-fake.sh) and a saved `orchestrator_capabilities`
# answer: every enabled T3 provider instance becomes a provider keyed by its
# instance id, with its driver, its own account's quota source, an auth verdict
# (T3's own, else the auth command's); a routes table model no instance lists is
# warned about; --write saves them, a re-run keeps the owner's edits, and the
# legacy CLI-named keys give way.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/super-agent-setup-lib.sh
reset() {
  rm -f "$fleet" "$SA_FAKE/calls" "$SA_FAKE/environments.json" "$SA_FAKE/gh-auth.json"
  sa_machine laptop 12 32768
  sa_provider claude 0 "$claude_ok"; sa_provider codex 0 "$codex_ok"; sa_provider agy 0 "$agy_ok"
  sa_github alice
}

# --- provider instances: setup proposes each enabled T3 instance, its quota source and auth ------------
# the saved `orchestrator_capabilities` answer: two Claude instances (the default one signed out, the
# second with its own home), Codex, Pi with agy models, and a disabled Cursor
claude_b=$(jq -cn --arg r $'Current session: 2% used · resets x\nCurrent week (all models): 20% used · resets y' '{result:$r}')
inst_reset() {
  reset
  sa_instances "$tmp/inst.json" claudeAgent:claudeAgent:unauth claudeAgent_b:claudeAgent:home=/acct/b pi:pi cursor:cursor:disabled
  sa_account claude b 0 "$claude_b"
}
inst_reset
out=$(P --name laptop --instances "$tmp/inst.json"); rc=$?
check_rc "a proposal over saved instances exits 0" 0 "$rc"
f=$(jq -c .fleet <<<"$out")
check "every enabled instance is a provider keyed by its instance id (a driver no instance covers keeps its CLI key); a disabled one is left out" 'agy claudeAgent claudeAgent_b codex pi' \
  "$(jq -r '.providers | keys | join(" ")' <<<"$f")"
check "the old CLI-named claude key is not proposed beside the instances" null "$(jq -c '.providers.claude' <<<"$f")"
check "each carries its driver" 'claude claude pi' \
  "$(jq -r '[.providers.claudeAgent.driver, .providers.claudeAgent_b.driver, .providers.pi.driver] | join(" ")' <<<"$f")"
check "an instance with a home reads its own account: env set from homePath" '{"CLAUDE_CONFIG_DIR":"/acct/b"}' "$(jq -c .providers.claudeAgent_b.env <<<"$f")"
check "the quota command and a Claude auth command are recorded" 'claude -p "/usage" --output-format json|claude auth status' \
  "$(jq -r '.providers.claudeAgent_b | "\(.quota_command)|\(.auth_command)"' <<<"$f")"
check "T3's own verdict marks the signed-out instance failed, with its reason" 'failed Provider is not authenticated.' \
  "$(jq -r '.providers.claudeAgent | "\(.auth) \(.auth_reason)"' <<<"$f")"
check "T3's verdict is recorded with source t3 and a UTC check time" 't3 true' \
  "$(jq -r '.providers.claudeAgent | "\(.auth_source) \(.auth_checked | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$"))"' <<<"$f")"
check "an ok instance records no auth source or date" 'null null' \
  "$(jq -r '.providers.claudeAgent_b | "\(.auth_source) \(.auth_checked)"' <<<"$f")"
check "an instance whose auth command passes is ok, and its own account's quota was read" 'ok available' \
  "$(jq -r '.providers.claudeAgent_b | "\(.auth) \(.status)"' <<<"$f")"
check "the auth command ran under the instance's account" 1 "$(grep -c '^claude auth status' "$SA_FAKE/calls")"
check "Pi is a provider with its agy quota command" 'pi agy -p /usage --output-format json' \
  "$(jq -r '.providers.pi | "\(.driver) \(.quota_command)"' <<<"$f")"
check "no provider gets a models map or a route allowance: the routes table names the models" '[]' \
  "$(jq -c '[.providers[] | select(has("models") or has("route"))]' <<<"$f")"
check "a table model no instance of its driver lists is warned about, once, naming its rows" \
  'routes: claude-fable-5-2 (research): no claude instance lists it' "$(jq -r '.warnings[] | select(contains("claude-fable"))' <<<"$out")"
check "a model the instances list is not" 0 "$(jq '[.warnings[] | select(contains("claude-opus-5-5"))] | length' <<<"$out")"
check "its quota was read through agy" available "$(jq -r .providers.pi.status <<<"$f")"
check "the proposal lists each instance with driver, quota source and auth result" \
  'claudeAgent|claude|the default account|failed claudeAgent_b|claude|CLAUDE_CONFIG_DIR=/acct/b|ok pi|pi|the caller'"'"'s own account|unknown' \
  "$(jq -r '[.instances[] | "\(.instance_id)|\(.driver)|\(.quota_source)|\(.auth)"] | join(" ")' <<<"$out")"
check "a Claude instance with no env beside another one is warned about" 'claudeAgent: no env set' \
  "$(jq -r '.warnings[] | select(startswith("claudeAgent:")) | .[0:23]' <<<"$out")"
check "nothing was written" absent "$([ -e "$fleet" ] && echo present || echo absent)"

# an auth command that fails, with no T3 verdict, is recorded as command-sourced with a check time
inst_reset
sa_instances "$tmp/inst-cmd.json" claudeAgent_b:claudeAgent:home=/acct/b
sa_claude_auth b 1
out=$(P --name laptop --instances "$tmp/inst-cmd.json")
check "a failing auth command is recorded failed, source command, with a UTC check time" 'failed command true' \
  "$(jq -r '.fleet.providers.claudeAgent_b | "\(.auth) \(.auth_source) \(.auth_checked | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$"))"' <<<"$out")"

# --- cursor and grok: no usage read, an explicit unknown quota; grok's auth from its CLI, cursor's from T3 -----------
# measured 2026-11-09: `grok usage` exits 1 and says to run /usage in grok; `grok models` exits 0 either way and
# prints "You are logged in with grok.com." or "You are not authenticated.", so grok auth greps that line. Cursor has
# no CLI of its own: `agent` on PATH is the Grok binary where Grok is installed (it printed the same grok.com line),
# so cursor's auth is only T3's row: empty constraints are ok, a not-authenticated constraint is failed.
inst_reset
sa_instances "$tmp/inst-cg.json" cursor:cursor grok:grok
sa_provider grok 0 'You are logged in with grok.com.'; sa_provider agent 0 'You are logged in with grok.com.'
out=$(P --name laptop --instances "$tmp/inst-cg.json"); f=$(jq -c .fleet <<<"$out")
check "cursor and grok are providers with no quota command" 'null null' "$(jq -r '"\(.providers.cursor.quota_command) \(.providers.grok.quota_command)"' <<<"$f")"
check "their quota is an explicit unknown with a reason, not unavailable" 'unknown unknown no non-interactive usage read for driver grok' \
  "$(jq -r '"\(.providers.cursor.status) \(.providers.grok.status) \(.providers.grok.reason)"' <<<"$f")"
check "grok auth is measured by its CLI; a cursor row with empty constraints is ok" 'ok ok' "$(jq -r '"\(.providers.grok.auth) \(.providers.cursor.auth)"' <<<"$f")"
check "no CLI ran for cursor: the fake agent recorded no call" 0 "$(grep -c '^agent ' "$SA_FAKE/calls")"
check "the auth command is recorded for grok only: grok models, filtered for the signed-in line" 'true null' \
  "$(jq -r '"\(.providers.grok.auth_command | startswith("grok models") and contains("You are logged in")) \(.providers.cursor.auth_command)"' <<<"$f")"
check "the proposal's fleet file carries no auth_command for cursor" false "$(jq -r '.providers.cursor | has("auth_command")' <<<"$f")"
check "the instance list carries both" 'cursor|unknown|ok grok|unknown|ok' "$(jq -r '[.instances[] | "\(.instance_id)|\(.status)|\(.auth)"] | join(" ")' <<<"$out")"
sa_instances "$tmp/inst-cg2.json" grok:grok:unauth cursor:cursor:unauth
out=$(P --name laptop --instances "$tmp/inst-cg2.json")
check "T3's own not-authenticated verdict still wins for grok" failed "$(jq -r .fleet.providers.grok.auth <<<"$out")"
check "a cursor row that is not authenticated reads failed with that reason, though agent prints a signed-in line" 'failed Provider is not authenticated.' \
  "$(jq -r '.fleet.providers.cursor | "\(.auth) \(.auth_reason)"' <<<"$out")"

# --- each Claude instance reads its own account: ~ expanded, and no env means the default account ------------
# measured 2026-11-08: a literal `~` in CLAUDE_CONFIG_DIR logs the CLI out, and a caller's own value leaks into
# an instance that sets none; Codex keeps the caller's environment
inst_reset
sa_instances "$tmp/inst-home.json" claudeAgent:claudeAgent claudeAgent_b:claudeAgent:home='~/x' codex:codex
sa_claude_auth other 1
rm -f "$SA_FAKE/config-dirs"
out=$(HOME=/h CLAUDE_CONFIG_DIR=/other P --name laptop --instances "$tmp/inst-home.json")
check "a ~ homePath is kept as T3 wrote it in the proposal" '{"CLAUDE_CONFIG_DIR":"~/x"}' "$(jq -c .fleet.providers.claudeAgent_b.env <<<"$out")"
check "each Claude command sees its own config dir: HOME/x, none; Codex keeps the caller's" 'agy|/other claude|/h/x claude|<unset> codex|/other' \
  "$(LC_ALL=C sort -u "$SA_FAKE/config-dirs" | tr '\n' ' ' | sed 's/ $//')"
check "the instance with no env passes its auth command though the caller's account is signed out" 'ok ok' \
  "$(jq -r '.fleet.providers | "\(.claudeAgent.auth) \(.claudeAgent_b.auth)"' <<<"$out")"
check "its quota source says the default account" 'the default account' "$(jq -r '.instances[] | select(.instance_id == "claudeAgent") | .quota_source' <<<"$out")"

# --- a home path from T3's settings file, for a row that carries none (measured: real rows have no homePath) ------
inst_reset
sa_instances "$tmp/inst-nohome.json" claudeAgent_b:claudeAgent
printf '{"providerInstances":{"claudeAgent_b":{"driver":"claudeAgent","enabled":true,"config":{"homePath":"/acct/b"}},"pi":{"driver":"pi"}}}\n' > "$tmp/t3-settings.json"
out=$(P --name laptop --instances "$tmp/inst-nohome.json" --settings "$tmp/t3-settings.json")
check "the settings file's homePath becomes the instance's CLAUDE_CONFIG_DIR, and its account's quota is read" '{"CLAUDE_CONFIG_DIR":"/acct/b"} available' \
  "$(jq -r '.fleet.providers.claudeAgent_b | "\(.env | tostring) \(.status)"' <<<"$out")"
out=$(P --name laptop --instances "$tmp/inst-nohome.json" --settings "$tmp/none.json" 2>/dev/null); rc=$?
check_rc "a settings file that is missing exits 2" 2 "$rc"
# a home path holding a newline is one word of `env`'s arguments, never the program it runs
sa_instances "$tmp/inst-nl.json" claudeAgent_b:claudeAgent
printf '{"providerInstances":{"claudeAgent_b":{"config":{"homePath":"/acct/x\\ntouch"}}}}\n' > "$tmp/t3-nl.json"
sa_account claude touch 0 "$claude_b"
out=$(P --name laptop --instances "$tmp/inst-nl.json" --settings "$tmp/t3-nl.json")
check "a newline in the home path does not replace the command that runs" available "$(jq -r '.fleet.providers.claudeAgent_b.status' <<<"$out")"

# --write saves them, and a re-run keeps the owner's edits and refreshes what was probed
inst_reset
S --write --name laptop --instances "$tmp/inst.json" >/dev/null
check "--write saves the instances" 'claudeAgent claudeAgent_b codex pi' "$(jq -r '[.providers | keys[] | select(. != "agy")] | join(" ")' "$fleet")"
jq '.routes.triage = [{driver: "pi", model: "x", effort: null}] | .providers.claudeAgent.env = {CLAUDE_CONFIG_DIR: "/acct/a"} | .providers.claudeAgent_b.quota_command = "claude -p /usage --output-format json"' "$fleet" > "$tmp/edit.json" && mv "$tmp/edit.json" "$fleet"
sa_instances "$tmp/inst.json" claudeAgent:claudeAgent claudeAgent_b:claudeAgent:home=/acct/b pi:pi
sa_account claude a 0 "$claude_b"
out=$(S --write --name laptop --instances "$tmp/inst.json")
check "the owner's routes table survives" '[{"driver":"pi","model":"x","effort":null}]' "$(jq -c .routes.triage "$fleet")"
check "so do an env and a quota command the owner edited" '{"CLAUDE_CONFIG_DIR":"/acct/a"} claude -p /usage --output-format json' \
  "$(jq -r '"\(.providers.claudeAgent.env | tostring) \(.providers.claudeAgent_b.quota_command)"' "$fleet")"
check "an instance T3 now reports signed in is refreshed to ok" 'ok' "$(jq -r .providers.claudeAgent.auth "$fleet")"
check "and its warning is gone with its env set" 0 "$(jq '[.warnings[] | select(startswith("claudeAgent:"))] | length' <<<"$out")"

# an old file keyed by CLI name gives way to the instances that cover its drivers
inst_reset
sa_instances "$tmp/inst.json" claudeAgent:claudeAgent claudeAgent_b:claudeAgent:home=/acct/b codex:codex pi:pi
printf '{"providers":{"claude":{"driver":"claude","quota_command":"claude -p /usage"},"codex":{"driver":"codex","quota_command":"x"}}}\n' > "$fleet"
S --write --name laptop --instances "$tmp/inst.json" >/dev/null
check "the legacy claude key is replaced, so route never launches on an instance T3 lacks" 'agy claudeAgent claudeAgent_b codex pi' "$(jq -r '.providers | keys | join(" ")' "$fleet")"
# a legacy claude key whose driver T3 lists only disabled goes too, named in removed
printf '{"providers":{"claude":{"driver":"claude","quota_command":"claude -p /usage"}}}\n' > "$fleet"
sa_instances "$tmp/inst.json" claudeAgent:claudeAgent:disabled pi:pi
out=$(S --write --name laptop --instances "$tmp/inst.json")
check "a legacy claude key over a driver T3 lists only disabled is removed" 'false ["claude"]' "$(jq -c '.providers | has("claude")' "$fleet") $(jq -c .removed <<<"$out")"

# a codex instance is proposed its own quota floors, a claude one the file's alone (#1392); a re-run keeps the owner's
inst_reset
sa_instances "$tmp/inst.json" claudeAgent:claudeAgent codex:codex
S --write --name laptop --instances "$tmp/inst.json" >/dev/null
check "a codex instance is proposed a 5 hour floor of 0.3 and a weekly reserve of 0.1" '0.3 0.1' \
  "$(jq -r '.providers.codex | "\(.five_hour_floor) \(.weekly_reserve)"' "$fleet")"
check "a claude instance carries none of its own" 'null null' "$(jq -r '.providers.claudeAgent | "\(.five_hour_floor) \(.weekly_reserve)"' "$fleet")"
check "the file's own floors stay at their defaults" '0.1 0.05' "$(jq -r '"\(.five_hour_floor) \(.weekly_reserve)"' "$fleet")"
jq '.providers.codex.five_hour_floor = 0.5' "$fleet" > "$tmp/edit.json" && mv "$tmp/edit.json" "$fleet"
S --write --name laptop --instances "$tmp/inst.json" >/dev/null
check "a re-run keeps the owner's floor and proposes the rest" '0.5 0.1' "$(jq -r '.providers.codex | "\(.five_hour_floor) \(.weekly_reserve)"' "$fleet")"
jq '.providers.codex.weekly_reserve = 2' "$fleet" > "$tmp/edit.json" && mv "$tmp/edit.json" "$fleet"
out=$(S --write --name laptop --instances "$tmp/inst.json" 2>/dev/null); rc=$?
check_rc "a provider floor outside 0 to 1 in the file is refused" 2 "$rc"
check "by name" "$fleet: codex: five_hour_floor and weekly_reserve must be fractions 0 to 1" "$(jq -r .error <<<"$out")"

# a bare array of rows is an instance list too (#1444): the saved answer's `providers` array alone
inst_reset
sa_instances "$tmp/inst-full.json" claudeAgent:claudeAgent pi:pi
jq -c .providers "$tmp/inst-full.json" > "$tmp/inst-bare.json"
out=$(P --name laptop --instances "$tmp/inst-bare.json"); rc=$?
check "a bare array of rows exits 0 with its instances listed" '0 claudeAgent pi' "$rc $(jq -r '[.instances[].instance_id] | join(" ")' <<<"$out")"

# a provider entry keyed by an instance T3 no longer lists, or reports disabled, is removed (#1444)
stale_reset() { # the file holds claudeAgent and claudeAgent_b, both Claude instances
  inst_reset
  sa_provider claude 0 "$claude_b"
  sa_instances "$tmp/inst.json" claudeAgent:claudeAgent claudeAgent_b:claudeAgent:home=/acct/b
  S --write --name laptop --instances "$tmp/inst.json" >/dev/null
}
stale_reset
sa_instances "$tmp/inst-dis.json" claudeAgent:claudeAgent claudeAgent_b:claudeAgent:disabled
out=$(P --name laptop --instances "$tmp/inst-dis.json")
check "--propose shows the removal and writes nothing" 'false ["claudeAgent_b"] true' \
  "$(jq -c '.fleet.providers | has("claudeAgent_b")' <<<"$out") $(jq -c .removed <<<"$out") $(jq 'has("claudeAgent_b")' <<<"$(jq .providers "$fleet")")"
out=$(S --write --name laptop --instances "$tmp/inst-dis.json")
check "an entry whose T3 row is disabled is removed, the CLI-named agy kept, and removed names it" 'false true ["claudeAgent_b"]' \
  "$(jq -c '.fleet.providers | has("claudeAgent_b")' <<<"$out") $(jq -c '.fleet.providers | has("agy")' <<<"$out") $(jq -c .removed <<<"$out")"
check "and the written file lacks it" false "$(jq '.providers | has("claudeAgent_b")' "$fleet")"
# route never picks the removed instance: quota over the written fleet, then the route
bash "$s/quota.sh" --fleet "$fleet" > "$tmp/q-written.json"
check "quota reads no entry for it, and route picks the enabled instance" 'false claudeAgent' \
  "$(jq -c '.providers | has("claudeAgent_b")' "$tmp/q-written.json") $(bash "$s/route.sh" --job triage --fleet "$fleet" --quota "$tmp/q-written.json" | jq -r .instance_id)"
stale_reset
sa_instances "$tmp/inst-gone.json" claudeAgent:claudeAgent
out=$(S --write --name laptop --instances "$tmp/inst-gone.json")
check "an entry whose instance T3 no longer lists is removed too" 'false ["claudeAgent_b"]' \
  "$(jq -c '.providers | has("claudeAgent_b")' "$fleet") $(jq -c .removed <<<"$out")"
stale_reset
check "a run that removes nothing names nothing" '[]' "$(S --write --name laptop --instances "$tmp/inst.json" | jq -c .removed)"
stale_reset
sa_instances "$tmp/inst-codex.json" codex:codex
out=$(S --write --name laptop --instances "$tmp/inst-codex.json")
check "an entry whose driver no T3 row has is kept" 'true []' "$(jq -c '.providers | has("claudeAgent_b")' "$fleet") $(jq -c .removed <<<"$out")"
# an instance whose id is its driver kind (codex:codex) is T3's, not CLI-named: disabled, it goes
inst_reset
sa_instances "$tmp/inst-cx.json" claudeAgent:claudeAgent codex:codex
S --write --name laptop --instances "$tmp/inst-cx.json" >/dev/null
sa_instances "$tmp/inst-cx.json" claudeAgent:claudeAgent codex:codex:disabled
out=$(S --write --name laptop --instances "$tmp/inst-cx.json")
check "a disabled instance keyed by its own driver kind is removed and named" 'false ["codex"]' "$(jq -c '.providers | has("codex")' "$fleet") $(jq -c .removed <<<"$out")"

# the instance list is refused by name when it is not one
inst_reset
printf 'nope\n' > "$tmp/badinst.json"
out=$(P --instances "$tmp/badinst.json" 2>/dev/null); rc=$?
check_rc "an instance file that is not JSON exits 2" 2 "$rc"
check "and names it" "$tmp/badinst.json: not JSON" "$(jq -r .error <<<"$out")"
printf '{"providers":[{"driverKind":"pi"}]}\n' > "$tmp/badinst.json"
out=$(P --instances "$tmp/badinst.json" 2>/dev/null); rc=$?
check_rc "a row with no providerInstanceId exits 2" 2 "$rc"
check "naming the field" "$tmp/badinst.json: every row needs a providerInstanceId and a driverKind" "$(jq -r .error <<<"$out")"
out=$(P --instances "$tmp/none.json" 2>/dev/null); rc=$?
check_rc "a missing instance file exits 2" 2 "$rc"

finish
