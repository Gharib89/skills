#!/usr/bin/env bash
# super-agent's `place`, driven through its command line over a fleet file, a
# ledger and the fake `t3` (tests/super-agent-fake.sh): this machine first, a GPU
# machine for GPU work, an unreachable or ill-equipped machine skipped, a
# remote launch carrying the machine's environment id, GPU work with no GPU
# machine up recorded as waiting, and no machine ever linked by it.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-on-machine-lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/tools" "$tmp/fake"
for t in bash env jq awk sed grep cat mktemp mv rm mkdir dirname basename tr head tail date timeout sort cut find wc diff chmod; do
  ln -s "$(command -v $t)" "$tmp/tools/$t" || exit 2
done
export PATH="$tmp/bin:$tmp/tools" SA_FAKE=$tmp/fake XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
fleet=$tmp/fleet.json led=$tmp/ledger.json
cat > "$fleet" <<'JSON'
{"thread_ram_floor_gb": 4,
 "machines": {
  "home": {"cores": 8, "slots": 3, "reserve": 1, "max_load": 8, "gpu": null, "gh_logins": ["alice", "bob"]},
  "gpubox": {"environment_id": "env-gpu", "ssh": "gpubox.lan", "cores": 16, "slots": 4, "max_load": 16, "gpu": "RTX 4090", "gh_logins": ["alice"]},
  "plain": {"environment_id": "env-plain", "ssh": "plain.lan", "cores": 4, "slots": 2, "max_load": 4, "gpu": null, "gh_logins": ["alice", "bob"]},
  "zghost": {"slots": 2, "max_load": 4, "gpu": null},
  "znas": {"ssh": "admin@nas", "check_only": true}}}
JSON
envs='[{"environmentId":"env-gpu","label":"gpubox","status":"reachable"},{"environmentId":"env-plain","label":"plain","status":"reachable"}]'
P() { bash "$s/place.sh" --fleet "$fleet" --ledger "$led" --own home --repo Gharib89/skills "$@"; }
# readings <machine> <load1> <free_gb>: what `probe.sh` measures on that machine over ssh
readings() { sa_on_machine "$1.lan" sa_machine "$1" 8 32768; sa_on_machine "$1.lan" sa_load "$2" "$(($3 * 1024))"; }
reset() {
  rm -rf "$led" "$SA_FAKE/calls" "$SA_FAKE/ssh-calls" "$SA_FAKE/ssh"; mkdir -p "$SA_FAKE/ssh"; sa_machine home 8 16384; sa_load 0.5 12288
  sa_environments "$envs"
  readings gpubox 1 20; readings plain 0.5 6
}

# --- the contract every script keeps ------------------------------------------
out=$(bash "$s/place.sh" --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage line" "usage: place" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
check "--help writes nothing on stderr" "" "$(cat "$tmp/err")"
out=$(bash "$s/place.sh" --bogus 2>/dev/null); rc=$?
check "a bad flag answers the usage line" "$(sed -n 1p <<<"$(bash "$s/place.sh" --help)")" "$(jq -r .error <<<"$out")"
check_rc "a bad flag exits 2" 2 "$rc"

# --- this machine first ----------------------------------------------------------
reset
out=$(P); rc=$?
check_rc "a placement exits 0" 0 "$rc"
check "this machine is picked when it fits, with no environment id" \
  '{"machine":"home","environment_id":null,"local":true}' "$(jq -c .placed <<<"$out")"
check "and no other machine was looked at" '[]' "$(jq -c .considered <<<"$out")"
check "nothing waits" false "$(jq .waiting <<<"$out")"

# --- a full own machine hands over to the next that fits, by its environment id ------
sa_load 9 12288
out=$(P)
check "an own machine over its load limit is passed over" \
  '{"machine":"home","outcome":"refused:load"}' "$(jq -c '.considered[0]' <<<"$out")"
check "the next linked machine takes the launch, and its environment id is what the launch passes" \
  '{"machine":"gpubox","environment_id":"env-gpu","local":false}' "$(jq -c .placed <<<"$out")"
sa_load 0.5 2048
check "an own machine short of free RAM is passed over too" gpubox "$(P | jq -r .placed.machine)"

# --- a linked machine's reading is probe.sh run over its ssh string ---------------------
reset
sa_load 9 12288
out=$(P)
check "the reading was taken over ssh: the fleet's string and bash -s -- --json" 1 "$(grep -c $'^gpubox.lan\tbash -s -- --json$' "$SA_FAKE/ssh-calls")"
check "and the measured load and free RAM decided the placement, not the fleet file" \
  '{"machine":"gpubox","environment_id":"env-gpu","local":false}' "$(jq -c .placed <<<"$out")"
readings gpubox 99 20
check "a measured load over the limit is refused" '{"machine":"gpubox","outcome":"refused:load"}' "$(P | jq -c '.considered[1]')"
readings gpubox 1 1
check "and so is measured free RAM under the floor" '{"machine":"gpubox","outcome":"refused:ram"}' "$(P | jq -c '.considered[1]')"
reset
sa_load 9 12288
sa_ssh gpubox.lan 255 "" "ssh: connect to host gpubox.lan port 22: Connection refused"
out=$(P)
check "a machine whose probe over ssh fails has no reading, and the next candidate is tried" \
  '{"machine":"gpubox","outcome":"skipped:no-reading"}' "$(jq -c '.considered[1]' <<<"$out")"
check "which takes the launch" plain "$(jq -r .placed.machine <<<"$out")"
jq 'del(.machines.plain.ssh)' "$fleet" > "$tmp/nossh.json"
out=$(bash "$s/place.sh" --fleet "$tmp/nossh.json" --ledger "$led" --own home --repo Gharib89/skills --exclude gpubox)
check "a machine with no ssh string has no reading either, and nothing is probed for it" \
  '[{"machine":"home","outcome":"refused:load"},{"machine":"gpubox","outcome":"skipped:excluded"},{"machine":"plain","outcome":"skipped:no-reading"}]' "$(jq -c '.considered[:3]' <<<"$out")"
check "so nothing fits and the ticket waits, never a placement on a guess" '[null,true]' "$(jq -c '[.placed, .waiting]' <<<"$out")"

# --- GPU work goes to the machine with the GPU ---------------------------------------
reset
out=$(P --gpu)
check "GPU work skips this machine though it fits" \
  '{"machine":"gpubox","environment_id":"env-gpu","local":false}' "$(jq -c .placed <<<"$out")"
check "naming why" '{"machine":"home","outcome":"skipped:no-gpu"}' "$(jq -c '.considered[0]' <<<"$out")"

# --- an unreachable machine is skipped for the next that fits ---------------------------
sa_environments '[{"environmentId":"env-gpu","label":"gpubox","status":"unreachable"},{"environmentId":"env-plain","label":"plain","status":"reachable"}]'
sa_load 9 12288
out=$(P)
check "the machine that is down is skipped" '{"machine":"gpubox","outcome":"skipped:unreachable"}' "$(jq -c '.considered[1]' <<<"$out")"
check "and the next one that fits takes it" plain "$(jq -r .placed.machine <<<"$out")"
rm -f "$SA_FAKE/environments.json"
out=$(P --number 9 2>/dev/null); rc=$?
check_rc "an environment list that fails is a tooling fault, exit 2" 2 "$rc"
check "and records no waiting row, since reachability is unknown, not down" 0 \
  "$(jq '(.waiting // []) | length' "$led" 2>/dev/null || echo 0)"

# --- GPU work with no GPU machine up waits in the ledger -------------------------------
reset
sa_environments '[{"environmentId":"env-gpu","label":"gpubox","status":"unreachable"},{"environmentId":"env-plain","label":"plain","status":"reachable"}]'
out=$(P --gpu --number 42)
check "GPU work with its machine down is placed nowhere" '[null,true]' "$(jq -c '[.placed, .waiting]' <<<"$out")"
check "and the reason says it was the GPU" gpu "$(jq -r '.reason | split(":")[0]' <<<"$out")"
check "the ledger records it as waiting" \
  '{"key":"Gharib89/skills#42","reason":"gpu: no reachable machine with a GPU"}' \
  "$(jq -c '.waiting[0] | {key, reason}' "$led")"
check "no entry, thread or slot is taken" '{}' "$(jq -c .entries "$led")"
sa_environments "$envs"
out=$(P --gpu --number 42)
check "once the GPU machine is up the same ticket is placed" gpubox "$(jq -r .placed.machine <<<"$out")"
check "and its waiting row is gone" '[]' "$(jq -c .waiting "$led")"

# --- the account the repo needs ----------------------------------------------------------
reset
sa_load 9 12288
out=$(P --account bob)
check "a machine without the repo's gh login is skipped" '{"machine":"gpubox","outcome":"skipped:account"}' "$(jq -c '.considered[1]' <<<"$out")"
check "the next one holding the login takes it" plain "$(jq -r .placed.machine <<<"$out")"

# --- a machine the caller excludes -------------------------------------------------------
out=$(P --exclude gpubox)
check "an excluded machine is skipped" '{"machine":"gpubox","outcome":"skipped:excluded"}' "$(jq -c '.considered[1]' <<<"$out")"
check "and the launch goes on" plain "$(jq -r .placed.machine <<<"$out")"

# --- nothing fits: waiting, with each reason ------------------------------------------------
reset
sa_load 9 12288
readings gpubox 99 20; readings plain 0.5 1
out=$(P --number 7)
check "no machine fits: waiting, nothing placed" '[null,true]' "$(jq -c '[.placed, .waiting]' <<<"$out")"
check "each refusal is named" 'refused:load refused:load refused:ram' "$(jq -r '[.considered[].outcome | select(startswith("refused"))] | join(" ")' <<<"$out")"
check "a machine the fleet holds with no environment id cannot be launched on" \
  '{"machine":"zghost","outcome":"skipped:no-environment"}' "$(jq -c '.considered[] | select(.machine == "zghost")' <<<"$out")"
check "a check-only machine is never placed on" '{"machine":"znas","outcome":"skipped:no-environment"}' \
  "$(jq -c '.considered[] | select(.machine == "znas")' <<<"$out")"
check "and the ledger holds it as waiting" 'Gharib89/skills#7' "$(jq -r '.waiting[0].key' "$led")"
# the row placement wrote is on the owner's queue: reconcile lists it ready, for place to try again
sa_issue Gharib89/skills 7 open
check "reconcile lists a row placement wrote as ready" '["Gharib89/skills#7"]' "$(bash "$s/reconcile.sh" --ledger "$led" | sed -n 1p | jq -c '[.ready[].key]')"

# A finished triage can wait for capacity before its ship launch.
reset
sa_finished_triage "$led" Gharib89/skills 7
sa_load 9 12288
readings gpubox 99 20; readings plain 99 6
out=$(P --number 7); rc=$?
check_rc "finished triage can wait for a ship placement" 0 "$rc"
check "the old entry stays while the new launch waits" '["closed","Gharib89/skills#7"]' "$(jq -c '[.entries["Gharib89/skills#7"].stage,.waiting[0].key]' "$led")"
sa_load 0.5 12288
out=$(P --number 7)
check "capacity clears the wait" '["home",0]' "$(jq -cn --argjson p "$out" --slurpfile l "$led" '[$p.placed.machine,($l[0].waiting | length)]')"
bash "$s/ledger.sh" --ledger "$led" add --repo Gharib89/skills --number 7 --thread new --worktree /new --branch new --kind ship >/dev/null
check "the ship launch replaces the triage entry" '["ship","new","launched"]' "$(jq -c '.entries["Gharib89/skills#7"] | [.kind,.thread,.stage]' "$led")"
sa_load 9 12288
check_rc "an open entry cannot also wait" 2 "$(P --number 7 >/dev/null 2>&1; echo $?)"

# --- the same repo beside itself -------------------------------------------------------------
reset
bash "$s/ledger.sh" --ledger "$led" add --repo Gharib89/skills --number 1 --thread t-1 --worktree /wt/1 --branch b-1 --machine home --area skills/ship-run >/dev/null
check "a same-repo ticket with an overlapping area waits, whichever machine" true "$(P --area skills/ship-run/scripts | jq .waiting)"
check "with the ticket in the way named" 1 "$(P --area skills/ship-run | jq '.reason | test("skills#1") | if . then 1 else 0 end')"
check "an apart area is placed beside it" home "$(P --area skills/drive-session | jq -r .placed.machine)"

# --- a rethread of a ticket the ledger already holds ---------------------------------------
reset
bash "$s/ledger.sh" --ledger "$led" add --repo Gharib89/skills --number 1 --thread t-1 --worktree /wt/1 --branch b-1 --machine home --area skills/ship-run >/dev/null
out=$(P --area skills/ship-run --number 1); rc=$?
check_rc "a rethread does not conflict with its own open entry" 0 "$rc"
check "and is placed, its own slot not counted" home "$(jq -r .placed.machine <<<"$out")"

# --- a machine the fleet file lacks as this one is not a candidate -----------------------
reset
out=$(bash "$s/place.sh" --fleet "$fleet" --ledger "$led" --own elsewhere --repo Gharib89/skills)
check "an own key the fleet file does not hold is skipped, not refused" gpubox "$(jq -r .placed.machine <<<"$out")"

# --- no machine is ever linked ---------------------------------------------------------------
check "no call of any run above was a link, unlink or launch" 0 "$(grep -c '^t3 environment \(link\|unlink\)\|^t3 thread start' "$SA_FAKE/calls")"
check "the fleet file holds no key, only ssh strings, and placement calls ssh only to run the probe" "0 0" \
  "$(jq '[.. | strings | select(test("\\.pem|id_rsa|PRIVATE KEY"))] | length' "$fleet") $(grep '^ssh ' "$SA_FAKE/calls" | grep -vc 'bash -s -- --json$')"
# --- a repo pinned to one machine runs only there -----------------------------------------
reset
jq '.repos = {"gharib89/skills": {"machine": "gpubox"}}' "$fleet" > "$tmp/pinned.json"
PP() { bash "$s/place.sh" --fleet "$tmp/pinned.json" --ledger "$led" --own home --repo Gharib89/skills; }
out=$(PP)
check "a pinned repo skips this machine even when it fits, matched without case" 'gpubox {"machine":"home","outcome":"skipped:pinned"}' \
  "$(jq -r .placed.machine <<<"$out") $(jq -c '.considered[0]' <<<"$out")"
check "and a machine other than the pin is never considered" 0 "$(jq '[.considered[] | select(.machine == "plain")] | length' <<<"$out")"
sa_load 9 12288
sa_environments '[{"environmentId":"env-gpu","label":"gpubox","status":"unreachable"},{"environmentId":"env-plain","label":"plain","status":"reachable"}]'
out=$(PP)
check "a pinned machine that is down means the ticket waits, never another machine" 'null true' "$(jq -r '"\(.placed) \(.waiting)"' <<<"$out")"
reset
jq '.repos = {"other/repo": {"machine": "gpubox"}}' "$fleet" > "$tmp/pinned-other.json"
check "another repo's pin changes nothing here" home "$(bash "$s/place.sh" --fleet "$tmp/pinned-other.json" --ledger "$led" --own home --repo Gharib89/skills | jq -r .placed.machine)"
jq '.repos = {"gharib89/skills": {"machine": "nowhere"}}' "$fleet" > "$tmp/pinned-bad.json"
out=$(bash "$s/place.sh" --fleet "$tmp/pinned-bad.json" --ledger "$led" --own home --repo Gharib89/skills 2>/dev/null); rc=$?
check "a pin naming a machine the fleet file lacks exits 2, naming it" "2 1" "$rc $(jq -r .error <<<"$out" | grep -c nowhere)"

finish
