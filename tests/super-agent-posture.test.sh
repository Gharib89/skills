#!/usr/bin/env bash
# super-agent's `posture`, driven through its command line over a fleet file with a
# Monday to Friday 09:00-18:00 work week and fake `t3` on PATH
# (tests/super-agent-fake.sh): `away` and `back` write the posture file with their
# start time, off hours follow the work week and hours, and the T3 Connect
# publishing switch runs on `away` and on a tick that crosses a work-hours edge,
# is recorded only once T3 confirms it, and is retried by the next tick otherwise.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake"
export SA_FAKE=$tmp/fake TZ=UTC PATH="$tmp/bin:$PATH"
sa_fake_install "$tmp/bin"
led=$tmp/state/ledger.json post=$tmp/state/posture.json fleet=$tmp/fleet.json
jq -n '{work_week: [1,2,3,4,5], work_hours: "09:00-18:00"}' > "$fleet"
# at <time>: epoch seconds of a UTC time; Mon 2026-11-23 is a Monday
at() { date -u -d "$1" +%s; }
# P <time> <args>: posture.sh at that time
P() { local t=$1; shift; SA_NOW=$(at "$t") bash "$s/posture.sh" --ledger "$led" --fleet "$fleet" "$@"; }
calls() { local n; n=$(grep -c "$1" "$SA_FAKE/calls" 2>/dev/null); echo "${n:-0}"; }
reset() { rm -rf "$tmp/state" "$SA_FAKE/calls" "$SA_FAKE/publish"; unset SA_T3_PUBLISH_RC SA_T3_STATUS_LINE; }

# --- the contract every script keeps ------------------------------------------
out=$(bash "$s/posture.sh" --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage line" "usage: posture" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
out=$(bash "$s/posture.sh" --bogus 2>/dev/null); rc=$?
check "a bad flag answers the usage line" "$(sed -n 1p <<<"$(bash "$s/posture.sh" --help)")" "$(jq -r .error <<<"$out")"
check_rc "a bad flag exits 2" 2 "$rc"
reset
check_rc "a bare call exits 2" 2 "$(P 'Mon 2026-11-23 13:50' >/dev/null 2>&1; echo $?)"
check_rc "away until a malformed time exits 2" 2 "$(P 'Mon 2026-11-23 13:50' away until 5pm >/dev/null 2>&1; echo $?)"
printf 'nope\n' > "$tmp/bad-fleet.json"
check_rc "an unreadable fleet file exits 2" 2 "$(SA_NOW=$(at 'Mon 2026-11-23 13:50') bash "$s/posture.sh" --ledger "$led" --fleet "$tmp/bad-fleet.json" show >/dev/null 2>&1; echo $?)"
for bad in '{"away":"x"}' '[1]' '{"back":{"at":"x"}}' '{"published":"maybe"}' '' '{}{}'; do
  reset; mkdir -p "$tmp/state"; printf '%s\n' "$bad" > "$post"
  out=$(P 'Mon 2026-11-23 13:50' show 2>/dev/null); rc=$?
  check_rc "a posture file shaped ${bad:-(a blank line)} exits 2" 2 "$rc"
  check "its JSON error names the file: ${bad:-(a blank line)}" true "$(jq --arg f "$post" '.error | startswith($f)' <<<"$out")"
done
check "a wrong field is named" true "$(jq '.error | contains("away")' <<<"$(printf '{"away":"x"}\n' > "$post"; P 'Mon 2026-11-23 13:50' show 2>/dev/null)")"

# --- show writes nothing; off hours follow the work week and hours ---------------
reset
check "show at Monday 13:50 is present" present "$(P 'Mon 2026-11-23 13:50' show | jq -r .posture.kind)"
check "show at Monday 22:00 is off hours" off-hours "$(P 'Mon 2026-11-23 22:00' show | jq -r .posture.kind)"
check "show at Monday 09:00, the start, is present" present "$(P 'Mon 2026-11-23 09:00' show | jq -r .posture.kind)"
check "show at Monday 08:59 is off hours" off-hours "$(P 'Mon 2026-11-23 08:59' show | jq -r .posture.kind)"
check "show at Monday 18:00, the end, is off hours" off-hours "$(P 'Mon 2026-11-23 18:00' show | jq -r .posture.kind)"
check "show at Saturday 12:00 is off hours" off-hours "$(P 'Sat 2026-11-28 12:00' show | jq -r .posture.kind)"
check "show writes no posture file" absent "$([ -e "$post" ] && echo present || echo absent)"
check "show touches no T3" 0 "$(calls connect)"

# --- away and back write the posture file with their start time -------------------
reset
out=$(P 'Mon 2026-11-23 13:50' away); rc=$?
check_rc "away exits 0" 0 "$rc"
check "away records its start and ends at the next work start" "$(at 'Mon 2026-11-23 13:50') $(at 'Tue 2026-11-24 09:00')" \
  "$(jq -r '.away | "\(.since) \(.until)"' "$post")"
check "away answers the posture after it and the switch it ran (nothing was published yet)" "away on true" \
  "$(jq -r '"\(.posture.kind) \(.publish.wanted) \(.publish.ok)"' <<<"$out")"
out=$(P 'Mon 2026-11-23 15:00' away)
check "retyping away keeps the stretch's start" "$(at 'Mon 2026-11-23 13:50')" "$(jq -r .away.since "$post")"
P 'Mon 2026-11-23 16:00' back >/dev/null
check "back records its time and the stretch it ended" "$(at 'Mon 2026-11-23 16:00') $(at 'Mon 2026-11-23 13:50')" \
  "$(jq -r '.back | "\(.at) \(.since)"' "$post")"
check "back removes the away" null "$(jq -c '.away // null' "$post")"
check "back in work hours sets no present_until" null "$(jq -c '.present_until // null' "$post")"
reset
P 'Mon 2026-11-23 13:50' back >/dev/null
check "back typed while present records a null since" null "$(jq -c '.back.since' "$post")"

reset
P 'Fri 2026-11-27 13:50' away >/dev/null
check "away on Friday ends at Monday 09:00" "$(at 'Mon 2026-11-30 09:00')" "$(jq -r .away.until "$post")"
reset
P 'Mon 2026-11-23 13:50' away until 17:00 >/dev/null
check "away until 17:00 at 13:50 ends the same day" "$(at 'Mon 2026-11-23 17:00')" "$(jq -r .away.until "$post")"
reset
P 'Mon 2026-11-23 18:30' away until 17:00 >/dev/null
check "away until 17:00 at 18:30 ends the next day" "$(at 'Tue 2026-11-24 17:00')" "$(jq -r .away.until "$post")"

# --- away and back typed in off hours ---------------------------------------------
reset
out=$(P 'Mon 2026-11-23 22:00' away)
check "away typed at Monday 22:00 opts in: away, not quiet, publish on" "away false on" \
  "$(jq -r '.posture | "\(.kind) \(.quiet) \(.publish)"' <<<"$out")"
check "and the switch ran connect publish" 1 "$(calls '^t3 connect publish$')"
check "and recorded published on" on "$(jq -r .published "$post")"
reset
P 'Mon 2026-11-23 22:00' back >/dev/null
check "back typed at Monday 22:00 keeps present until Tuesday 18:00" "$(at 'Tue 2026-11-24 18:00')" "$(jq -r .present_until "$post")"
check "show at Tuesday 03:00 is present" present "$(P 'Tue 2026-11-24 03:00' show | jq -r .posture.kind)"
check "show at Tuesday 18:30 is off hours" off-hours "$(P 'Tue 2026-11-24 18:30' show | jq -r .posture.kind)"
check "back switches nothing" 0 "$(calls connect)"
P 'Tue 2026-11-24 03:00' away >/dev/null
check "away removes present_until and back" "none none" "$(jq -r '[(.present_until // "none"), (.back // "none")] | join(" ")' "$post")"

# --- tick: the publishing switch against the fake t3 -------------------------------
reset
mkdir -p "$tmp/state"; printf '{"published":"on"}\n' > "$post"
out=$(P 'Mon 2026-11-23 18:01' tick); rc=$?
check_rc "a tick at the start of off hours exits 0" 0 "$rc"
check "it disables publishing, then reads the status" "t3 connect publish --disable|t3 connect status" \
  "$(grep '^t3 connect' "$SA_FAKE/calls" | paste -sd'|')"
check "and records published off" off "$(jq -r .published "$post")"
check "and answers the switch" '{"wanted":"off","ok":true,"status":"Publish agent activity: disabled"}' "$(jq -c .publish <<<"$out")"
rm -f "$SA_FAKE/calls"
out=$(P 'Mon 2026-11-23 18:02' tick)
check "a second tick calls nothing" 0 "$(calls t3)"
check "and answers publish null" null "$(jq -c .publish <<<"$out")"
P 'Tue 2026-11-24 09:01' tick >/dev/null
check "a tick at Tuesday 09:01 switches publishing on" "enabled on" "$(cat "$SA_FAKE/publish") $(jq -r .published "$post")"
check "and it was connect publish, not --disable" 1 "$(calls '^t3 connect publish$')"
reset
P 'Mon 2026-11-23 22:00' away >/dev/null
check "away at Monday 22:00 switches on against the fake" "enabled on" "$(cat "$SA_FAKE/publish") $(jq -r .published "$post")"

# --- a failed switch is not recorded, so the next tick retries ----------------------
reset
mkdir -p "$tmp/state"; printf '{"published":"on"}\n' > "$post"
out=$(SA_T3_STATUS_LINE='Publish agent activity: unknown' P 'Mon 2026-11-23 18:01' tick 2>"$tmp/err"); rc=$?
check_rc "a status line other than disabled exits 1" 1 "$rc"
check "and says on stderr the switch, the t3 exit and the line it read" \
  "posture: switching publishing off failed: t3 exit 0, status line Publish agent activity: unknown" "$(cat "$tmp/err")"
check "it answers ok false with the line" '{"wanted":"off","ok":false,"status":"Publish agent activity: unknown","exit":0}' "$(jq -c .publish <<<"$out")"
check "and leaves published as it was" on "$(jq -r .published "$post")"
out=$(SA_T3_STATUS_LINE='Something else' P 'Mon 2026-11-23 18:02' tick 2>"$tmp/err"); rc=$?
check_rc "a status with no publish line exits 1" 1 "$rc"
check "and says the line is null" null "$(jq -c .publish.status <<<"$out")"
check "and stderr says it read none" "posture: switching publishing off failed: t3 exit 0, status line none" "$(cat "$tmp/err")"
out=$(SA_T3_PUBLISH_RC=3 P 'Mon 2026-11-23 18:03' tick 2>"$tmp/err"); rc=$?
check_rc "a failing publish command exits 1" 1 "$rc"
check "and stderr names its exit" "posture: switching publishing off failed: t3 exit 3, status line none" "$(cat "$tmp/err")"
check "with its exit code" "false 3" "$(jq -r '.publish | "\(.ok) \(.exit)"' <<<"$out")"
check "and published still unchanged" on "$(jq -r .published "$post")"
out=$(P 'Mon 2026-11-23 18:04' tick); rc=$?
check_rc "the next tick, with T3 healthy, succeeds" 0 "$rc"
check "and records published off" off "$(jq -r .published "$post")"
reset
out=$(SA_T3_PUBLISH_RC=3 P 'Mon 2026-11-23 22:00' away 2>"$tmp/err"); rc=$?
check_rc "away whose switch fails exits 1" 1 "$rc"
check "and says why on stderr" "posture: switching publishing on failed: t3 exit 3, status line none" "$(cat "$tmp/err")"
check "yet the away itself is recorded" away "$(jq -r .posture.kind <<<"$out")"

# --- the switch is mirrored to every linked machine over its fleet-file ssh string ---
source tests/super-agent-on-machine-lib.sh
mfleet=$tmp/machines-fleet.json
jq -n '{work_week: [1,2,3,4,5], work_hours: "09:00-18:00", machines: {
  alpha: {environment_id: "env-a", ssh: "alpha"}, beta: {environment_id: "env-b", ssh: "me@beta"},
  gamma: {ssh: "gamma", check_only: true}}}' > "$mfleet"
M() { local t=$1; shift; SA_NOW=$(at "$t") bash "$s/posture.sh" --ledger "$led" --fleet "$mfleet" "$@"; }
mreset() { reset; rm -rf "$SA_FAKE/machines" "$SA_FAKE/ssh-calls"; rm -f "$SA_FAKE/ssh"/*; sa_on_machine alpha true; sa_on_machine me@beta true; }
mstate() { cat "$SA_FAKE/machines/${1/beta/me@beta}/publish" 2>/dev/null || echo untouched; }
scalls() { local n; n=$(grep -c "^$1"$'\t' "$SA_FAKE/ssh-calls" 2>/dev/null); echo "${n:-0}"; }
off_cmd='t3 connect publish --disable && t3 connect status' on_cmd='t3 connect publish && t3 connect status'

mreset
mkdir -p "$tmp/state"; printf '{"published":"on"}\n' > "$post"
out=$(M 'Mon 2026-11-23 18:01' tick); rc=$?
check_rc "a change to off hours exits 0" 0 "$rc"
check "it runs the disable form on every linked machine" "disabled disabled" "$(mstate alpha) $(mstate beta)"
check "each machine's command is the fixed disable and status read, one ssh call each" "1 1" "$(scalls alpha) $(scalls me@beta)"
check "and the status is read back there, recorded per machine" "off off" "$(jq -r '.remote_published | "\(.alpha) \(.beta)"' "$post")"
check "the answer names each machine's result" '[{"machine":"alpha","wanted":"off","ok":true,"status":"Publish agent activity: disabled"},{"machine":"beta","wanted":"off","ok":true,"status":"Publish agent activity: disabled"}]' "$(jq -c .remote <<<"$out")"
check "a check-only machine is not touched" 0 "$(scalls gamma)"
check "and not recorded" null "$(jq -c '.remote_published.gamma' "$post")"
rm -f "$SA_FAKE/ssh-calls"
M 'Mon 2026-11-23 18:02' tick >/dev/null
check "a second tick sends no ssh call" 0 "$(wc -l 2>/dev/null < <(cat "$SA_FAKE/ssh-calls" 2>/dev/null))"
M 'Tue 2026-11-24 09:01' tick >/dev/null
check "a change to work hours runs the enable form on every linked machine" "enabled enabled" "$(mstate alpha) $(mstate beta)"
check "and records on" "on on" "$(jq -r '.remote_published | "\(.alpha) \(.beta)"' "$post")"
mreset
M 'Mon 2026-11-23 22:00' away >/dev/null
check "away runs the enable form on every linked machine" "enabled enabled" "$(mstate alpha) $(mstate beta)"
check "back switches no machine" "" "$(rm -f "$SA_FAKE/ssh-calls"; M 'Mon 2026-11-23 23:00' back >/dev/null; cat "$SA_FAKE/ssh-calls" 2>/dev/null)"

# a machine that does not answer keeps its last state; the next tick retries it, and no need is raised
mreset
mkdir -p "$tmp/state"; printf '{"published":"on","remote_published":{"alpha":"on","beta":"on"}}\n' > "$post"
sa_ssh me@beta 255 '' 'ssh: connect to host beta port 22: Connection refused'
out=$(M 'Mon 2026-11-23 18:01' tick 2>"$tmp/err"); rc=$?
check_rc "a machine that did not answer leaves the tick at exit 0" 0 "$rc"
check "the others are switched" "disabled" "$(mstate alpha)"
check "it keeps its last state" "off on" "$(jq -r '.remote_published | "\(.alpha) \(.beta)"' "$post")"
check "the answer says why" "false 255" "$(jq -r '.remote[1] | "\(.ok) \(.exit)"' <<<"$out")"
check "the local switch is unaffected" off "$(jq -r .published "$post")"
check "no need is recorded" absent "$([ -e "$led" ] && echo present || echo absent)"
rm -f "$SA_FAKE/ssh-calls"
M 'Mon 2026-11-23 18:06' tick >/dev/null
check "the next tick retries only the machine still on" "0 1" "$(scalls alpha) $(scalls me@beta)"
rm -f "$SA_FAKE/ssh"/*
M 'Mon 2026-11-23 18:11' tick >/dev/null
check "and sets it once it answers" "disabled off" "$(mstate beta) $(jq -r .remote_published.beta "$post")"
mreset
mkdir -p "$tmp/state"; printf '{"published":"on","remote_published":{"alpha":"on","beta":"on"}}\n' > "$post"
SA_T3_STATUS_LINE='Publish agent activity: unknown' M 'Mon 2026-11-23 18:01' tick >/dev/null 2>&1
check "a status that does not read the wanted line is not recorded" "on on" "$(jq -r '.remote_published | "\(.alpha) \(.beta)"' "$post")"

# a machine whose T3 hangs is cut off by the time limit, and the posture file's lock is free meanwhile
mreset
mkdir -p "$tmp/state"; printf '{"published":"on","remote_published":{"alpha":"on","beta":"on"}}\n' > "$post"
printf '#!/usr/bin/env bash\nexec /usr/bin/sleep 5\n' > "$SA_FAKE/machines/me@beta/bin/t3"; chmod +x "$SA_FAKE/machines/me@beta/bin/t3"
SA_REMOTE_TIMEOUT=2 M 'Mon 2026-11-23 18:01' tick >"$tmp/hung.out" 2>/dev/null & hung=$!
for _ in $(seq 40); do grep -q "^me@beta"$'\t' "$SA_FAKE/ssh-calls" 2>/dev/null && break; /usr/bin/sleep 0.05; done
check "the lock is let go while a machine is still being asked" "free" "$([ -e "$post.lock" ] && echo held || echo free)"
wait "$hung"; rc=$?
check_rc "a hung machine leaves the exit code 0" 0 "$rc"
check "it is recorded as a failure with the ssh exit" "false" "$(jq -r '.remote[] | select(.machine == "beta") | .ok' "$tmp/hung.out")"
check "it keeps its last state, the answering machine is recorded" "off on" "$(jq -r '.remote_published | "\(.alpha) \(.beta)"' "$post")"

# the only remote commands are the fixed publish command and the status read
mreset
M 'Mon 2026-11-23 18:01' tick >/dev/null; M 'Tue 2026-11-24 09:01' tick >/dev/null
check "every remote command is the fixed disable or enable form" "$(printf '%s\n' "$off_cmd" "$on_cmd" | sort | paste -sd'|')" "$(cut -f2 "$SA_FAKE/ssh-calls" | sort -u | paste -sd'|')"

# a malformed remote_published is refused like the other fields
mreset; mkdir -p "$tmp/state"; printf '{"remote_published":{"alpha":"maybe"}}\n' > "$post"
check_rc "a remote_published value other than on or off exits 2" 2 "$(M 'Mon 2026-11-23 13:50' show >/dev/null 2>&1; echo $?)"

finish
