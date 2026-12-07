#!/usr/bin/env bash
# super-agent's recurring check (#1390): `ledger check` records a read-only command
# on a timer, refusing an interval under 5 minutes and a command off the allow-list;
# `checks.sh`, which the wake timer runs at the end of every tick, runs each due check with
# no model and wakes the super agent's own thread through the fake `t3` with one
# `Recurring check:` line only on a changed result, a crossed threshold, a failed
# command or a missed run. A `--once` check ends on its first changed or crossed
# fire, any check expires after 30 days, a machine check runs through
# `machine-check.sh`, and the status block lists checks in the digest alone.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
mkdir -p "$tmp/fake/ssh"
export PATH="$tmp/bin:$PATH" SA_FAKE=$tmp/fake XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
T=1795000000
# fresh <case>: a state dir with the super agent's own thread `sa-1` and an empty ledger.
fresh() {
  d=$tmp/$1; mkdir -p "$d/fake/threads" "$d/fake/ssh"; : > "$d/fake/calls"
  export SA_FAKE=$d/fake
  led=$d/ledger.json fleet=$d/fleet.json val=$d/value log=$d/checks.jsonl
  bash "$s/ledger.sh" --ledger "$led" self sa-1 >/dev/null
  sa_thread sa-1 idle 4 0 '' ''
  printf '%s\n' '{"machines":{"server":{"ssh":"gharib@server"}}}' > "$fleet"
}
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }
add() { SA_NOW=$T L check "$@"; }
tick() { SA_NOW=$((T + $1)) bash "$s/checks.sh" --ledger "$led" --fleet "$fleet"; }
sends() { grep -c '^t3 thread send' "$SA_FAKE/calls" || :; }
last_send() { grep '^t3 thread send' "$SA_FAKE/calls" | tail -n1 | cut -d' ' -f5-; }
field() { jq -r --arg k "check:$1" ".checks[\$k].$2" "$led"; }

# --- the contract every script keeps ------------------------------------------
out=$(bash "$s/checks.sh" --help); rc=$?
check "--help opens with its usage line" "usage: checks" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"

# --- refusals ---------------------------------------------------------------------
fresh refuse
refused() { add "$@" 2>/dev/null | jq -r .error; echo "${PIPESTATUS[0]}"; }
allow() { refused a --every 5 --changed --keep -- "$@" | tail -n1; }
off='not on the recurring check'"'"'s read-only allow-list'
check "an interval under 5 minutes is refused" "--every is at least 5 minutes, the wake timer's tick 2" "$(refused r1 --every 4 --changed --keep -- uptime | paste -sd' ')"
check "a command off the allow-list is refused" "$off: rm -rf /tmp/x 2" "$(refused r2 --every 5 --changed --keep -- rm -rf /tmp/x | paste -sd' ')"
check "a systemctl verb that writes is refused" "$off: systemctl restart t3code 2" "$(refused r3 --every 5 --changed --keep -- systemctl restart t3code | paste -sd' ')"
check "a gh verb that writes is refused" "$off: gh pr merge 5 2" "$(refused r4 --every 5 --changed --keep -- gh pr merge 5 | paste -sd' ')"
check "a curl flag outside the read-only set is refused" "$off: curl -X POST https://x.test 2" "$(refused r5 --every 5 --changed --keep -- curl -X POST https://x.test | paste -sd' ')"
check "a machine check with no threshold is refused" "a machine check takes --above or --below 2" "$(refused r6 --every 5 --changed --keep -- machine-check server load | paste -sd' ')"
check "a check needs --once or --keep" "a check takes --once or --keep 2" "$(refused r7 --every 5 --changed -- uptime | paste -sd' ')"
check "a check needs a condition" "a check takes --changed, --above or --below 2" "$(refused r8 --every 5 --keep -- uptime | paste -sd' ')"
check "nothing refused reached the ledger" "{}" "$(jq -c '.checks // {}' "$led")"
out=$(add ok --every 5 --changed --keep -- curl -fsS --max-time 10 https://x.test/metric); rc=$?
check_rc "an allowed command at 5 minutes is recorded" 0 "$rc"
check "its entry: kind, command, interval, condition, end and expiry 30 days on" \
  "check [\"curl\",\"-fsS\",\"--max-time\",\"10\",\"https://x.test/metric\"] 5 changed uncheck $(jq -rn --argjson t $((T + 30 * 86400)) '$t | todate')" \
  "$(jq -r '.entry | "\(.kind) \(.command | tojson) \(.every) \(.condition.kind) \(.ends) \(.expires)"' <<<"$out")"
check "a check takes no entry, so no slot" "{}" "$(jq -c .entries "$led")"
check "uncheck removes it" '{"key":"check:ok","removed":true} {}' "$(L uncheck ok) $(jq -c .checks "$led")"

# --- the allow-list against commands built to slip past it ----------------------------
fresh allowlist
check "systemctl --user with a writing verb is refused" 2 "$(allow systemctl --user restart t3code)"
check "systemctl -H, which reaches another machine, is refused" 2 "$(allow systemctl status -H gharib@server nginx)"
check "systemctl --host= is refused" 2 "$(allow systemctl status --host=server nginx)"
check "systemctl -M, a container, is refused" 2 "$(allow systemctl is-active -M box nginx)"
check "systemctl --user with a read verb and --no-pager is allowed" 0 "$(allow systemctl --user status --no-pager t3code)"
check "gh with a flag before a writing verb is refused" 2 "$(allow gh --repo o/r pr merge 5)"
check "curl -o, which writes a file, is refused" 2 "$(allow curl -o /tmp/f https://x.test)"
check "curl -o in a flag cluster is refused" 2 "$(allow curl -sSo /tmp/f https://x.test)"
check "a curl file: URL is refused" 2 "$(allow curl file:///etc/passwd)"
check "curl --max-time with no value is refused" 2 "$(allow curl https://x.test --max-time)"
check "a machine check with no check named is refused" 2 "$(allow machine-check server)"

# --- a due check runs; an unchanged result wakes nothing ---------------------------
fresh unchanged
printf 'v1\n' > "$val"
add c --every 5 --changed --keep -- cat "$val" >/dev/null
tick 0 >/dev/null; tick 300 >/dev/null
check "a due check is run by the timer script: last_run is the second tick" "$((T + 300)) 0" "$(field c last_run) $(sends)"
tick 539 >/dev/null
check "a check not yet due is not run" "$((T + 300))" "$(field c last_run)"
tick 540 >/dev/null
check "it is due a minute early, for the timer's jitter" "$((T + 540))" "$(field c last_run)"
out=$(SA_NOW=$((T + 840)) bash "$s/wake-timer.sh" --ledger "$led" --fleet "$fleet")
check "the wake timer runs the due check on its tick" "$((T + 840)) 0" "$(field c last_run) $(sends)"


# --- a changed result, a crossed threshold, a failed command and a missed run ------
printf 'v2\n' > "$val"; tick 1140 >/dev/null
check "a changed result sends one fixed line, none of the output" "1 Recurring check: check:c changed" "$(sends) $(last_send)"
tick 1440 >/dev/null
check "and the same result again sends nothing" 1 "$(sends)"

fresh threshold
printf '/dev/nvme0n1p2 468G 240G 80%% /\n' > "$val"
add t --every 5 --above 90 --keep -- cat "$val" >/dev/null
tick 0 >/dev/null
check "under the threshold: nothing sent" 0 "$(sends)"
printf '/dev/nvme0n1p2 468G 240G 90%% /\n' > "$val"; tick 300 >/dev/null
check "a value equal to the threshold is not over it" 0 "$(sends)"
printf '/dev/nvme0n1p2 468G 240G 95%% /\n' > "$val"; tick 600 >/dev/null
check "a crossed threshold sends one fixed line, read from the first whole-word number" "1 Recurring check: check:t crossed above 90: 95" "$(sends) $(last_send)"
printf '/dev/nvme0n1p2 468G 240G 96%% /\n' > "$val"; tick 900 >/dev/null
check "still over it: nothing more" 1 "$(sends)"

fresh failed
printf '5\n' > "$val"
add f --every 5 --changed --keep -- cat "$val" >/dev/null
tick 0 >/dev/null; rm -f "$val"; tick 300 >/dev/null
check "a failed command sends one fixed line, without its stderr" "1 Recurring check: check:f failed: exit 1" "$(sends) $(last_send)"
tick 600 >/dev/null
check "and failing again sends nothing" 1 "$(sends)"

fresh missed
printf '5\n' > "$val"
add m --every 10 --changed --keep -- cat "$val" >/dev/null
tick 0 >/dev/null; tick 1199 >/dev/null
check "a run under two intervals late is no missed run" 0 "$(sends)"
tick 2399 >/dev/null
check "a missed run, two intervals since the last, sends one fixed line" "1 Recurring check: check:m missed a run: last ran 20 minutes ago" "$(sends) $(last_send)"
check "and is logged for the scorecard" missed "$(jq -r 'select(.event == "missed") | .event' "$log")"

fresh unsent
printf '5\n' > "$val"
add u --every 5 --changed --keep -- cat "$val" >/dev/null
tick 0 >/dev/null; printf '6\n' > "$val"
SA_T3_SEND_RC=1 tick 300 >/dev/null
check "a fire the send could not deliver is logged unsent" false "$(jq -r 'select(.event == "fire") | .sent' "$log")"

# --- how a check ends ---------------------------------------------------------------
fresh once
printf '80\n' > "$val"
add o --every 5 --above 90 --once -- cat "$val" >/dev/null
tick 0 >/dev/null; printf '91\n' > "$val"; tick 300 >/dev/null
check "a --once check ends on its first crossed fire" "1 {} ended first-fire" \
  "$(sends) $(jq -c .checks "$led") $(jq -r 'select(.event == "ended") | "\(.event) \(.why)"' "$log")"
check "a --once check expires 30 days on too" "$(jq -rn --argjson t $((T + 30 * 86400)) '$t | todate')" "$(SA_NOW=$T L check o2 --every 5 --changed --once -- uptime | jq -r .entry.expires)"
fresh oncefail
printf '80\n' > "$val"
add o --every 5 --above 90 --once -- cat "$val" >/dev/null
tick 0 >/dev/null; rm -f "$val"; tick 300 >/dev/null
check "a failed fire leaves a --once check in place" "1 check:o" "$(sends) $(jq -r '.checks | keys[]' "$led")"

fresh keep
printf '5\n' > "$val"
add k --every 5 --changed --keep -- cat "$val" >/dev/null
tick $((30 * 86400 - 300)) >/dev/null
check "a --keep check still runs on day 29" "$((T + 30 * 86400 - 300))" "$(field k last_run)"
tick $((30 * 86400)) >/dev/null
check "and expires after 30 days, sending nothing" "{} 0 ended expired" \
  "$(jq -c .checks "$led") $(sends) $(jq -r 'select(.event == "ended") | "\(.event) \(.why)"' "$log")"

# --- a machine check with a threshold runs through the machine check script ----------
fresh machine
sa_ssh gharib@server 0 '0.40 0.30 0.20 1/100 123'
add mc --every 5 --above 2 --keep -- machine-check server load >/dev/null
tick 0 >/dev/null
check "it sends machine-check's fixed command over ssh" "gharib@server	cat /proc/loadavg && free -m" "$(tail -n1 "$SA_FAKE/ssh-calls")"
check "under its threshold: nothing sent" 0 "$(sends)"
sa_ssh gharib@server 0 '3.50 0.30 0.20 1/100 123'; tick 300 >/dev/null
check "over it: one fixed line" "Recurring check: check:mc crossed above 2: 3.50" "$(last_send)"
sa_ssh gharib@server 255 '' 'ssh: connect to host server port 22: Connection refused'; tick 600 >/dev/null
check "an unreachable machine is a failed command, named by its result alone" "Recurring check: check:mc failed: unreachable" "$(last_send)"
fresh machine2
add mc --every 5 --above 2 --keep -- machine-check server load >/dev/null
mkdir -p "$d/mcbin"; printf '#!/bin/sh\nexit 0\n' > "$d/mcbin/timeout"; chmod +x "$d/mcbin/timeout"
PATH="$d/mcbin:$PATH" tick 0 >/dev/null
check "a machine check with no answer is a failed command" "Recurring check: check:mc failed: no answer" "$(last_send)"

# --- a hand-edited check the runner cannot read is refused by name -------------------
fresh malformed
add b --every 5 --changed --keep -- uptime >/dev/null
put() { jq "$1" "$led" > "$led.tmp" && mv "$led.tmp" "$led"; }
refusal() { put ".checks[\"check:b\"] |= ($1)"; tick 0 2>/dev/null | jq -r .error; }
good='.every = 5 | .command = ["uptime"] | .condition = {kind: "changed"} | .ends = "uncheck" | .expires = "2099-01-01T00:00:00Z" | .last_run = null | .hash = null | .crossed = false | .failed = false'
put '.checks["check:b"].every = "five"'
out=$(tick 0 2>/dev/null); rc=$?
check "a malformed check stops the pass, named with its field" "2 check:b in $led is malformed: every" "$rc $(jq -r .error <<<"$out")"
for f in 'command = []' 'condition = {kind: "above"}' 'ends = "never"' 'expires = "garbage"' 'last_run = "abc"' 'hash = 5' 'crossed = "no"'; do
  name=${f%% =*}; [ "$name" != crossed ] || name="crossed or failed"
  check "a check whose $name is malformed is refused by that field" "check:b in $led is malformed: $name" "$(refusal "$good | .$f")"
done
check "a check of the shape ledger check writes passes" null "$(refusal "$good")"
put '.checks = [1]'
check "a checks map that is no object cannot be read" "cannot read the checks in $led" "$(tick 0 2>/dev/null | jq -r .error)"
put '.checks = {"check:b": {"key": "check:b", "every": "five"}}'
SA_NOW=$T bash "$s/wake-timer.sh" --ledger "$led" --fleet "$fleet" >/dev/null
check "and the wake timer raises it on the desktop" 1 "$(grep -c '^notify-send .*recurring checks' "$SA_FAKE/calls")"

# --- the checks run at the tick's end, so a slow check never delays a wake ----------
fresh order
printf 'v1\n' > "$val"
add c --every 5 --changed --keep -- cat "$val" >/dev/null
tick 0 >/dev/null; printf 'v2\n' > "$val"
L add --repo Gharib89/skills --number 5 --thread t-5 --worktree /wt/5 --branch feat/x-5 >/dev/null
L set Gharib89/skills#5 observed '{"status":"running","run_count":1,"pending":0,"pr":{"number":null,"state":"none"}}' >/dev/null
SA_NOW=$((T + 300)) bash "$s/wake-timer.sh" --ledger "$led" --fleet "$fleet" >/dev/null
check "the wake line is sent before the check's line" "Wake timer: Recurring check:" \
  "$(grep '^t3 thread send' "$SA_FAKE/calls" | cut -d' ' -f5-6 | tr '\n' ' ' | sed 's/ $//')"
echo garbage > "$d/wake-timer.state.json"; printf 'v3\n' > "$val"
SA_NOW=$((T + 600)) bash "$s/wake-timer.sh" --ledger "$led" --fleet "$fleet" >/dev/null
check "a tick stopped by a bad state file still runs the checks" "$((T + 600))" "$(field c last_run)"

# --- the status block lists checks in the digest alone --------------------------------
fresh status
add s1 --every 15 --below 3 --once -- pgrep -c t3 >/dev/null
plain=$(bash "$s/status.sh" --ledger "$led" | jq -r .block)
digest=$(bash "$s/status.sh" --ledger "$led" --digest | jq -r .block)
check "a plain block omits checks" "" "$plain"
check "the digest lists them" "Checks (1): check:s1 every 15m, below 3, ends on its first changed or crossed fire, expires $(jq -rn --argjson t $((T + 30 * 86400)) '$t | todate | .[:10]'): pgrep -c t3" "$digest"

finish
