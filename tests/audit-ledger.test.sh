#!/usr/bin/env bash
# The audit ledger (skills/ship-run/scripts/audit-ledger.sh) driven at its command
# line. Fakes stand in for the container, process and emulator listings
# (`docker`, `lsof`, `adb` on PATH, each answering from a fixture file), and
# the Host fake (tests/host-fake.sh) for the issue the PR closed. One real
# process, a `sleep` whose cwd is the worktree, proves a process entry is
# really stopped.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/audit-ledger.sh
work=$(mktemp -d)
sleeper=
trap '[ -z "$sleeper" ] || kill "$sleeper" 2>/dev/null; rm -rf "$work"' EXIT
repo=$work/repo; fix=$work/fix; rec=$work/rec; bin=$work/bin
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh LEDGER_FIX=$fix
mkdir -p "$repo" "$fix" "$rec/ship-audit-pr-9" "$bin" "$SHIP_FAKE"
: > "$rec/ship-audit-pr-9/run.md"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
repo=$(cd "$repo" && pwd -P)

# docker: `ps`, `volume ls` and `network ls` print their fixture, and fail
# when it is absent (a daemon that is down); a removal logs and succeeds.
cat > "$bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "ps "*) f=docker-ps ;;
  "volume ls") f=docker-volume ;;
  "network ls") f=docker-network ;;
  *) echo "docker $*" >> "$LEDGER_FIX/calls"; exit 0 ;;
esac
[ -f "$LEDGER_FIX/$f" ] && cat "$LEDGER_FIX/$f"
EOF
# lsof: the listeners for `-iTCP`, the working directories for `-d cwd`.
cat > "$bin/lsof" <<'EOF'
#!/usr/bin/env bash
case " $* " in
  *" -iTCP "*) f=lsof-listen ;;
  *) f=lsof-cwd ;;
esac
[ -f "$LEDGER_FIX/$f" ] || exit 1
cat "$LEDGER_FIX/$f"
EOF
# adb: `devices` prints its header and the fixture; anything else logs.
cat > "$bin/adb" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = devices ]; then
  [ -f "$LEDGER_FIX/adb-devices" ] || exit 1
  printf 'List of devices attached\n'; cat "$LEDGER_FIX/adb-devices"; exit 0
fi
echo "adb $*" >> "$LEDGER_FIX/calls"
EOF
chmod +x "$bin"/*
export PATH=$bin:$PATH

run() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-9 --scratchpad "$rec" 2>"$work/err" ); }
ledger() { cat "$rec/ship-audit-pr-9/ledger.json"; }

# The machine before the audit: one container, volume, network and listener
# that were already there, an emulator already booted, one file already
# untracked, and a process outside the worktree.
printf 'aaa111\told-db\n' > "$fix/docker-ps"
printf 'oldvol\n' > "$fix/docker-volume"
printf 'bridge\n' > "$fix/docker-network"
printf 'p100\ncnode\nf3\nn*:3000\n' > "$fix/lsof-listen"
printf 'p100\ncnode\nfcwd\nn/elsewhere\n' > "$fix/lsof-cwd"
printf 'emulator-5554\tdevice\n' > "$fix/adb-devices"
printf 'carried\n' > "$repo/carried.txt"

out=$(run before); rc=$?
check_rc "before records the baseline" 0 "$rc"
check "before names no unavailable listing" '[]' "$(jq -c .unavailable <<<"$out")"
check "before writes the baseline into the ledger" 1 "$(ledger | jq '.before.containers | length')"
out=$(run before); rc=$?
check_rc "a second before is refused, so the baseline is never reset" 1 "$rc"

# What the audit started: a container, a volume, a network, a dev server in
# the worktree listening on 8081, a listener from outside the worktree on
# 9000, a second emulator, and two untracked files.
( cd "$repo" && exec sleep 300 ) & sleeper=$!
printf 'aaa111\told-db\nbbb222\taudit-db\n' > "$fix/docker-ps"
printf 'oldvol\npgdata\n' > "$fix/docker-volume"
printf 'bridge\naudit-net\n' > "$fix/docker-network"
printf 'p100\ncnode\nf3\nn*:3000\np%s\ncsleep\nf4\nn127.0.0.1:8081\np200\ncpython\nf5\nn[::1]:9000\n' "$sleeper" > "$fix/lsof-listen"
printf 'p100\ncnode\nfcwd\nn/elsewhere\np%s\ncsleep\nfcwd\nn%s\np200\ncpython\nfcwd\nn/tmp\n' "$sleeper" "$repo" > "$fix/lsof-cwd"
printf 'emulator-5554\tdevice\nemulator-5556\tdevice\n' > "$fix/adb-devices"
printf 'KEY=1\n' > "$repo/.env.local"
mkdir -p "$repo/build" && printf x > "$repo/build/out"

out=$(run after); rc=$?
check_rc "after records the difference" 0 "$rc"
check "after adds what the audit started, and nothing that was there before" \
  "container:bbb222 emulator:emulator-5556 file:.env.local file:build/ network:audit-net port:8081 port:9000 process:$sleeper volume:pgdata" \
  "$(jq -r '.added | sort | join(" ")' <<<"$out")"
check "a process outside the worktree is no entry" 0 "$(ledger | jq '[.entries[] | select(.id == "process:200")] | length')"
check "a process entry carries its command line" "sleep 300" \
  "$(ledger | jq -r --arg id "process:$sleeper" '.entries[] | select(.id == $id) | .detail')"
out=$(run after); rc=$?
check "a second after adds nothing already recorded" '[]' "$(jq -c .added <<<"$out")"

# The ledger's own subshells run in the worktree too, and are alive while it
# reads them: an lsof that names every process above it, each with the
# worktree as its cwd, adds no entry.
cp "$bin/lsof" "$work/lsof.real-fake"
cat > "$bin/lsof" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" -iTCP "*) cat "$LEDGER_FIX/lsof-listen"; exit 0 ;; esac
cat "$LEDGER_FIX/lsof-cwd"
p=$PPID
while [ -n "$p" ] && [ "$p" -gt 1 ]; do printf 'p%s\ncbash\nfcwd\nn%s\n' "$p" "$LEDGER_REPO"; p=$(ps -o ppid= -p "$p" | tr -d ' '); done
EOF
out=$(LEDGER_REPO=$repo run after); rc=$?
check "the ledger's own processes are never entries" '[]' "$(jq -c .added <<<"$out")"
cp "$work/lsof.real-fake" "$bin/lsof"

# A listing that failed at the baseline is never diffed: everything would
# read as new.
mkdir -p "$rec/ship-audit-pr-8"; : > "$rec/ship-audit-pr-8/run.md"
mv "$fix/docker-ps" "$fix/docker-ps.saved"
out=$( cd "$repo" && bash "$mech" before --issue audit-pr-8 --scratchpad "$rec" 2>/dev/null )
check "a listing that fails is named unavailable" true "$(jq '.unavailable | index("containers") != null' <<<"$out")"
mv "$fix/docker-ps.saved" "$fix/docker-ps"
out=$( cd "$repo" && bash "$mech" after --issue audit-pr-8 --scratchpad "$rec" 2>/dev/null )
check "a listing unavailable at the baseline adds no entries" 0 "$(jq '[.added[] | select(startswith("container:"))] | length' <<<"$out")"
out=$( cd "$repo" && bash "$mech" after --issue audit-pr-7 --scratchpad "$rec" 2>/dev/null ); rc=$?
check_rc "after with no Run file is a usage error" 2 "$rc"

# The Verification's Teardown line: an item with an undo command, and a bare
# one that nothing can undo.
mkdir -p "$repo/docs/agents" "$repo/scripts"
cat > "$repo/docs/agents/ship.md" <<'EOF'
# Ship profile

## Verification

### device-run

Proves: p
Run: r
Timebox: 10 minutes
Teardown: test accounts = scripts/drop-accounts.sh, migration on the shared db

### unit-only

Proves: p
Run: r
EOF
printf '#!/bin/sh\necho dropped > teardown-ran\n' > "$repo/scripts/drop-accounts.sh"
chmod +x "$repo/scripts/drop-accounts.sh"
out=$(run teardown device-run); rc=$?
check_rc "teardown adds the entry's items" 0 "$rc"
check "teardown adds one entry per item" "teardown:device-run:migration on the shared db teardown:device-run:test accounts" \
  "$(jq -r '.added | sort | join(" ")' <<<"$out")"
check "an item's undo command is recorded" "scripts/drop-accounts.sh" \
  "$(ledger | jq -r '.entries[] | select(.id == "teardown:device-run:test accounts") | .undo')"
out=$(run teardown unit-only); rc=$?
check_rc "a Verification without a Teardown line is valid" 0 "$rc"
check "a Verification without a Teardown line adds nothing" '[]' "$(jq -c .added <<<"$out")"
out=$(run teardown no-such); rc=$?
check_rc "an unknown Verification is refused" 1 "$rc"

# The owner keeps the env file (a secret) and the outside listener.
out=$(run keep file:.env.local); rc=$?
check_rc "keep marks an entry kept" 0 "$rc"
run keep port:9000 >/dev/null
out=$(run keep file:nope); rc=$?
check_rc "keeping an unknown entry is refused" 1 "$rc"
check "the unknown entry is named" true "$(jq '.error | test("file:nope")' <<<"$out")"
out=$(run list); rc=$?
check "list prints the entries with their kept marks" "file:.env.local port:9000" \
  "$(jq -r '[.entries[] | select(.kept) | .id] | sort | join(" ")' <<<"$out")"

# Cleanup: the dev server's listener is gone once its process stops.
printf 'p100\ncnode\nf3\nn*:3000\n' > "$fix/lsof-listen.after"
cat > "$bin/lsof" <<'EOF'
#!/usr/bin/env bash
case " $* " in
  *" -iTCP "*) f=lsof-listen.after ;;
  *) f=lsof-cwd ;;
esac
[ -f "$LEDGER_FIX/$f" ] || exit 1
cat "$LEDGER_FIX/$f"
EOF
# The issue the PR closed, still assigned to the contributor and labelled.
printf '{"number":5,"state":"closed","assignees":["contrib"],"labels":["ready-for-agent","needs-triage","enhancement"]}\n' > "$SHIP_FAKE/host_issue_get.1.json"
printf '{"number":5,"state":"closed","assignees":[],"labels":["enhancement"]}\n' > "$SHIP_FAKE/host_issue_get.2.json"
out=$(run clean --closes 5); rc=$?
check_rc "clean exits 0 when every step landed" 0 "$rc"
check "clean removes every unkept entry it can undo" \
  "container:bbb222 emulator:emulator-5556 file:build/ network:audit-net port:8081 process:$sleeper teardown:device-run:test accounts volume:pgdata" \
  "$(jq -r '.removed | sort | join(" ")' <<<"$out")"
check "clean reports the kept entries" "file:.env.local port:9000" "$(jq -r '.kept | sort | join(" ")' <<<"$out")"
check "clean reports what it cannot undo, with why" "teardown:device-run:migration on the shared db" \
  "$(jq -r '[.cannot_undo[].id] | join(" ")' <<<"$out")"
check "the removals reached each tool" \
  "adb -s emulator-5556 emu kill|docker network rm audit-net|docker rm -f bbb222|docker volume rm pgdata" \
  "$(sort "$fix/calls" | paste -sd'|')"
check "the teardown command ran in the worktree" dropped "$(cat "$repo/teardown-ran" 2>/dev/null)"
check "the kept secret is still on disk" "KEY=1" "$(cat "$repo/.env.local")"
check "the untracked build output is gone" false "$([ -e "$repo/build" ] && echo true || echo false)"
check "the process is stopped" false "$(kill -0 "$sleeper" 2>/dev/null && echo true || echo false)"
check "clean releases the contributor's claim and the triage roles" \
  'host_issue_get host_issue_unassign host_issue_remove_label host_issue_remove_label host_issue_get ' \
  "$(cut -f1 "$SHIP_FAKE/calls" | tr '\n' ' ')"
check "the role labels are the ones removed, the Kind label stays" "needs-triage ready-for-agent" \
  "$(jq -r '.issue.labels_removed | sort | join(" ")' <<<"$out")"
check "the issue reads back released" true "$(jq .issue.released <<<"$out")"
check "the contributor is unassigned" contrib "$(jq -r '.issue.unassigned | join(" ")' <<<"$out")"

# A second clean has nothing left to remove and repeats no removal; its
# report still names what the first one removed.
first=$(jq -c '.removed | sort' <<<"$out")
: > "$fix/calls"
out=$(run clean); rc=$?
check_rc "a second clean exits 0" 0 "$rc"
check "a second clean reports the earlier removals" "$first" "$(jq -c '.removed | sort' <<<"$out")"
check "a second clean calls no tool" "" "$(cat "$fix/calls")"
check "without --closes the issue step is skipped" null "$(jq .issue <<<"$out")"

# A listener the audit's process did not hold stays, and is reported.
mkdir -p "$rec/ship-audit-pr-6"; : > "$rec/ship-audit-pr-6/run.md"
printf 'p100\ncnode\nf3\nn*:3000\n' > "$fix/lsof-listen.after"
( cd "$repo" && bash "$mech" before --issue audit-pr-6 --scratchpad "$rec" >/dev/null 2>&1 )
printf 'p100\ncnode\nf3\nn*:3000\np200\ncpython\nf5\nn[::1]:9000\n' > "$fix/lsof-listen.after"
( cd "$repo" && bash "$mech" after --issue audit-pr-6 --scratchpad "$rec" >/dev/null 2>&1 )
out=$( cd "$repo" && bash "$mech" clean --issue audit-pr-6 --scratchpad "$rec" 2>/dev/null ); rc=$?
check "a listener still held is reported, naming its holder" "still listening, held by pid 200 (python)" \
  "$(jq -r '.cannot_undo[] | select(.id == "port:9000") | .why' <<<"$out")"
check_rc "a removal that did not land exits 1" 1 "$rc"

# Teardown items cleanup must refuse or report: an absolute path, a path out of
# the worktree, an executable given arguments, a file that is not executable,
# and one that fails; a second Teardown line in the same block still parses.
mkdir -p "$rec/ship-audit-pr-4"; : > "$rec/ship-audit-pr-4/run.md"
cat >> "$repo/docs/agents/ship.md" <<'EOF'

### odd

Proves: p
Run: r
Teardown: abs = /bin/true, up = ../x.sh, args = scripts/ok.sh --force, plain = scripts/plain.txt, fails = scripts/fail.sh, dotted = scripts/a..b.sh
Teardown: second = scripts/ok.sh
EOF
printf '#!/bin/sh\nexit 0\n' > "$repo/scripts/ok.sh"
cp "$repo/scripts/ok.sh" "$repo/scripts/a..b.sh"
printf '#!/bin/sh\necho boom; exit 3\n' > "$repo/scripts/fail.sh"
printf 'not a script\n' > "$repo/scripts/plain.txt"
chmod +x "$repo/scripts/ok.sh" "$repo/scripts/a..b.sh" "$repo/scripts/fail.sh"
run4() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-4 --scratchpad "$rec" 2>/dev/null ); }
out=$(run4 teardown odd); rc=$?
check_rc "a block with two Teardown lines is read" 0 "$rc"
check "both lines' items are added" "abs args dotted fails plain second up" \
  "$(jq -r '[.added[] | sub("teardown:odd:"; "")] | sort | join(" ")' <<<"$out")"
# A process entry whose pid now runs another command line is left running.
( cd "$repo" && exec sleep 301 ) & other=$!
jq -c --arg p "$other" '.entries += [{id: "process:\($p)", kind: "process", name: $p, detail: "node server.js", pid: null, undo: null, source: "after", kept: false, removed: false}]' \
  "$rec/ship-audit-pr-4/ledger.json" > "$work/l4" && mv "$work/l4" "$rec/ship-audit-pr-4/ledger.json"
out=$(run4 clean); rc=$?
check_rc "an undo that did not land exits 1" 1 "$rc"
check "only the runnable executables count as removed" "teardown:odd:dotted teardown:odd:second" \
  "$(jq -r '.removed | sort | join(" ")' <<<"$out")"
why() { jq -r --arg i "$1" '.cannot_undo[] | select(.id == $i) | .why' <<<"$out"; }
check "an absolute path is refused" "undo command /bin/true is not a path inside the worktree" "$(why teardown:odd:abs)"
check "a path out of the worktree is refused" "undo command ../x.sh is not a path inside the worktree" "$(why teardown:odd:up)"
check "an item with arguments names the rule" \
  "undo command scripts/ok.sh --force is not an executable in the worktree (an item names one, with no arguments)" "$(why teardown:odd:args)"
check "a file that is not executable is reported" \
  "undo command scripts/plain.txt is not an executable in the worktree (an item names one, with no arguments)" "$(why teardown:odd:plain)"
check "a failing undo is reported with its output" "scripts/fail.sh failed: boom " "$(why teardown:odd:fails)"
check "a pid running another command is reported" "pid $other now runs another command; left running" "$(why "process:$other")"
check "that process is left running" true "$(kill -0 "$other" 2>/dev/null && echo true || echo false)"
kill "$other" 2>/dev/null

# A file that is not a ledger is refused by name, by every verb, and left as
# it was.
printf '[1]\n' > "$rec/ship-audit-pr-4/ledger.json"
for verb in before after list "teardown odd" "keep x" clean; do
  # shellcheck disable=SC2086 # the verb and its argument, split on purpose
  out=$( cd "$repo" && bash "$mech" $verb --issue audit-pr-4 --scratchpad "$rec" 2>/dev/null ); rc=$?
  check_rc "$verb on a file that is not a ledger is a tooling error" 2 "$rc"
  check "$verb names the file as no ledger" true "$(jq '.error | test("is not an audit ledger")' <<<"$out")"
done
check "the file that is not a ledger is left as it was" '[1]' "$(cat "$rec/ship-audit-pr-4/ledger.json")"

# A live process this user cannot signal (pid 1, as a non-root user) is
# reported, never counted removed. Skipped wherever pid 1 would take the
# signal (as root, or in a container whose init runs as this user).
if ! kill -0 1 2>/dev/null; then
  printf '{"before": {}, "entries": []}\n' > "$rec/ship-audit-pr-4/ledger.json"
  jq -c --arg a "$(ps -o args= -p 1)" '.entries += [{id: "process:1", kind: "process", name: "1", detail: $a, pid: null, undo: null, source: "after", kept: false, removed: false}]' \
    "$rec/ship-audit-pr-4/ledger.json" > "$work/l4" && mv "$work/l4" "$rec/ship-audit-pr-4/ledger.json"
  out=$(run4 clean); rc=$?
  check_rc "a process that cannot be signalled exits 1" 1 "$rc"
  check "it is reported, not removed" "cannot signal pid 1" \
    "$(jq -r '.cannot_undo[] | select(.id == "process:1") | .why | sub(":.*"; "")' <<<"$out")"
fi

# A clean killed partway keeps each removal that landed, so a rerun repeats
# none: the second teardown kills clean after the first one ran.
mkdir -p "$rec/ship-audit-pr-3"; : > "$rec/ship-audit-pr-3/run.md"
cat >> "$repo/docs/agents/ship.md" <<'EOF'

### cut

Proves: p
Run: r
Teardown: first = scripts/count.sh, second = scripts/kill-clean.sh
EOF
printf '#!/bin/sh\necho x >> count-ran\n' > "$repo/scripts/count.sh"
# Scoped to this test's own record root, so no other run's clean matches.
printf '#!/bin/sh\npkill -9 -f "audit-ledger.sh clean --issue audit-pr-3 --scratchpad %s"\nexit 1\n' "$rec" > "$repo/scripts/kill-clean.sh"
chmod +x "$repo/scripts/count.sh" "$repo/scripts/kill-clean.sh"
run3() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-3 --scratchpad "$rec" 2>/dev/null ); }
run3 teardown cut >/dev/null
{ run3 clean; } >/dev/null 2>&1
check "the removal before the kill is saved" true \
  "$(jq '.entries[] | select(.id == "teardown:cut:first") | .removed' "$rec/ship-audit-pr-3/ledger.json")"
printf '#!/bin/sh\nexit 0\n' > "$repo/scripts/kill-clean.sh"
out=$(run3 clean)
check "a rerun does not repeat a removal that landed" 1 "$(wc -l < "$repo/count-ran" | tr -d ' ')"
check "the rerun's report names what the killed clean removed" "teardown:cut:first teardown:cut:second" \
  "$(jq -r '.removed | sort | join(" ")' <<<"$out")"

# A host that cannot load stops clean before it removes anything.
mkdir -p "$rec/ship-audit-pr-2"; : > "$rec/ship-audit-pr-2/run.md"
run2() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-2 --scratchpad "$rec" 2>/dev/null ); }
run2 teardown cut >/dev/null
: > "$repo/count-ran"
out=$(SHIP_HOST_ADAPTER=$work/no-such-adapter.sh run2 clean --closes 5); rc=$?
check_rc "a host that cannot load is a tooling error" 2 "$rc"
check "nothing was removed before it" "" "$(cat "$repo/count-ran")"
check "the ledger marks nothing removed" 0 "$(jq '[.entries[] | select(.removed)] | length' "$rec/ship-audit-pr-2/ledger.json")"

# A failed issue read still prints the removal report, naming the read.
export SHIP_FAKE=$work/fake2; mkdir -p "$SHIP_FAKE"
: > "$SHIP_FAKE/host_issue_get.1.fail"; printf '{"status": 404}\n' > "$SHIP_FAKE/host_issue_get.1.json"
out=$(run3 clean --closes 5); rc=$?
check_rc "an issue that cannot be read exits 1" 1 "$rc"
check "the report still prints" '{"removed":["teardown:cut:first","teardown:cut:second"],"cannot_undo":[]}' "$(jq -c '{removed: (.removed | sort), cannot_undo}' <<<"$out")"
check "the failed read is named" true "$(jq '.issue.error | test("cannot read issue 5")' <<<"$out")"
check "a failed read writes nothing" host_issue_get "$(cut -f1 "$SHIP_FAKE/calls" | paste -sd' ')"

# A failed write names the host's answer in issue.error.
export SHIP_FAKE=$work/fake3; mkdir -p "$SHIP_FAKE"
printf '{"number":5,"state":"closed","assignees":["contrib"],"labels":["enhancement"]}\n' > "$SHIP_FAKE/host_issue_get.1.json"
: > "$SHIP_FAKE/host_issue_unassign.1.fail"; printf '403\n' > "$SHIP_FAKE/host_issue_unassign.1.status"
out=$(run3 clean --closes 5 2>/dev/null); rc=$?
check_rc "a failed unassign exits 1" 1 "$rc"
check "the failed unassign is named with the host's answer" true "$(jq '.issue.error | test("cannot unassign contrib: .*403")' <<<"$out")"
check "the issue is still read back" "host_issue_get host_issue_unassign host_issue_get" "$(cut -f1 "$SHIP_FAKE/calls" | paste -sd' ')"

finish
