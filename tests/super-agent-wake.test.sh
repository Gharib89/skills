#!/usr/bin/env bash
# super-agent's wake command, driven through its command line over fake `t3` and `gh`
# on PATH (tests/super-agent-fake.sh): its contract, the reconcile answer it carries,
# whether anything is left to judge, and the watcher it leaves running. What it acts
# on (cleanup, launches) is tests/super-agent-wake-acts.test.sh's. Stamps are fixed:
# no test reads the clock.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'stopw; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake"
export PATH="$tmp/bin:$PATH" SA_FAKE=$tmp/fake XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
led=$tmp/ledger.json
# present whatever the real clock reads: off hours would hold the block (posture.json beside the ledger)
printf '{"present_until": 9999999999}\n' > "$tmp/posture.json"
repo=Gharib89/skills
# the JSON line of an answer; `PT` the whole answer, its text section after that line
P() { bash "$s/wake.sh" --ledger "$led" "$@" | sed -n 1p; }
PT() { bash "$s/wake.sh" --ledger "$led"; }
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }
R() { bash "$s/reconcile.sh" --ledger "$led" "$@" | sed -n 1p; }

# fixture: ticket 5, launched, a running thread, no PR, an open issue
fixture() {
  stopw; rm -f "$led" "$led.watch" "$SA_FAKE/calls"
  L add --repo $repo --number 5 --thread t-5 --worktree /wt/5 --branch feat/x-5 >/dev/null
  sa_thread t-5 running 1 0 /wt/5 feat/x-5
  sa_pr $repo feat/x-5 none
  sa_issue $repo 5 open
}
# a live process whose command line is a watch.sh, as the lock's pid
watcher() {
  mkdir -p "$tmp/w"; printf '#!/usr/bin/env bash\n/usr/bin/sleep 30\n' > "$tmp/w/watch.sh"
  bash "$tmp/w/watch.sh" & wpid=$!
  printf '%s\n' "$wpid" > "$led.watch"
}
stop() { pkill -P "$wpid" 2>/dev/null; kill "$wpid" 2>/dev/null; wait "$wpid" 2>/dev/null; }
stopw() { sa_stop_watcher "$led"; }
# runs: the JSON line's watcher is running, and its pid is a live watch.sh
runs() { jq -r '.watcher | "\(.running) \(.owed)"' <<<"$1"; }

# --- the contract every script keeps -------------------------------------------
out=$(bash "$s/wake.sh" --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage line" "usage: wake" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
check "--help writes nothing on stderr" "" "$(cat "$tmp/err")"
out=$(bash "$s/wake.sh" --nope 2>/dev/null); rc=$?
check "a malformed call answers its usage line" "$(sed -n 1p <<<"$(bash "$s/wake.sh" --help)")" "$(jq -r .error <<<"$out")"
check_rc "a malformed call exits 2" 2 "$rc"
check_rc "no ledger exits 2" 2 "$(bash "$s/wake.sh" >/dev/null 2>&1; echo $?)"
check_rc "a --stall-window of 0 exits 2" 2 "$(P --stall-window 0 >/dev/null 2>&1; echo $?)"
check_rc "a --wait-window of 0 exits 2" 2 "$(P --wait-window 0 >/dev/null 2>&1; echo $?)"

# --- a quiet wake with a live watcher ends the turn ----------------------------
fixture
R >/dev/null
watcher
out=$(PT); rc=$?
check_rc "a wake exits 0" 0 "$rc"
check "one JSON object opens the answer" 1 "$(sed -n 1p <<<"$out" | jq -s length)"
check "and its text section, the whole message, is the no-change line" "No change: 1 running" "$(sed 1d <<<"$out")"
out=$(sed -n 1p <<<"$out")
check "a live watcher with nothing changed is running and quiet" "true false null" "$(jq -r '[.watcher.running, .changed, (.summary | tostring)] | join(" ")' <<<"$out")"
check "and it starts no second one" "$wpid none" "$(jq -r '"\(.watcher.pid) \(.watcher.owed)"' <<<"$out")"
check "and it prints end_turn: the backstop wake posts that line alone" true "$(jq .end_turn <<<"$out")"
L need $repo#5 --action "Approve skills#5 held call" --reason permission-hold --why "the run asks to push" --answer-in https://t3.example/t/5 >/dev/null
all=$(bash "$s/wake.sh" --ledger "$led" --instance claude_small); out=$(sed -n 1p <<<"$all")
check "wake passes --instance on to the block" "Super agent on claude_small" "$(tail -1 <<<"$all")"
check "a raised need is posted in the text, the block's first line" "**Approve [skills#5](https://github.com/$repo/issues/5) held call?**" "$(sed -n 2p <<<"$all")"
check "and leaves nothing to judge: the text is the whole turn" "false null true" "$(jq -r '"\(.changed) \(.summary) \(.end_turn)"' <<<"$out")"
L unneed $repo#5 >/dev/null; L need $repo#5 --action "Approve skills#5 held call" --reason permission-hold --why "the run asks to push" --answer-in https://t3.example/t/5 >/dev/null
check "a changed wake ends with the changed block as its text section" "**Approve [skills#5](https://github.com/$repo/issues/5) held call?**" "$(PT | sed 1d | head -1)"
check "once raised and posted the wake is quiet again" false "$(P | jq .changed)"
L unneed $repo#5 >/dev/null; R >/dev/null
stop
out=$(P)
check "a lock holding a dead pid is a dead watcher, started again" "true watcher" "$(runs "$out")"
args=$(/bin/ps -p "$(jq .watcher.pid <<<"$out")" -o args=)
check "its pid is a live watch.sh, holding the lock" "yes $(cat "$led.watch")" \
  "$(grep -q 'watch\.sh' <<<"$args" && echo yes) $(jq .watcher.pid <<<"$out")"
check "and the wake ends the turn: nothing is left to judge" true "$(jq .end_turn <<<"$out")"
check "a second wake finds it running and starts none" "true none" "$(runs "$(P)")"
stopw; rm -f "$led.watch"
check "no lock is a dead watcher, started again" "true watcher" "$(runs "$(P)")"
stopw
/usr/bin/sleep 30 & other=$!
printf '%s\n' "$other" > "$led.watch"
check "a live process that is no watch.sh is a dead watcher, started again" "true watcher" "$(runs "$(P)")"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
stopw

# --- a change carries reconcile's answer ---------------------------------------
fixture
R >/dev/null
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "Stopped after the tests."
sa_pr $repo feat/x-5 open
watcher
out=$(P)
check "a stage that moved is a change" true "$(jq .changed <<<"$out")"
check "and the summary is the reconcile answer" "$repo#5 running at-rest" \
  "$(jq -r '.summary.entries[] | "\(.key) \(.from) \(.stage)"' <<<"$out")"
check "and a stall counted by it is named" "$repo#5 run-completed" "$(jq -r '.summary.stalled[] | "\(.key) \(.reason)"' <<<"$out")"
out=$(P)
check "the same rest seen again is quiet: an entry at rest is no change" "true false null" \
  "$(jq -r '[.watcher.running, .changed, (.summary | tostring)] | join(" ")' <<<"$out")"
stop

fixture
R >/dev/null
sa_pr $repo feat/x-5 merged
sa_thread t-5 idle 2 0 /wt/5 feat/x-5
watcher
out=$(P)
check "a merged entry's cleanup is done: a settle row for the model, no cleanup row" "$repo#5 0 false" \
  "$(jq -r '"\(.summary.settle[0].key) \(.summary.cleanup | length) \(.summary.settle | length > 1)"' <<<"$out")"
check "and its cleanup is no longer owed" false "$(jq --arg k "$repo#5" '.entries[$k].cleanup_owed' "$led")"
check "its verify row is printed for the model, and not acted on" "$repo#5 true" \
  "$(jq -r '.summary.verify[0].key' <<<"$out") $(jq --arg k "$repo#5" '.entries[$k].verify_owed' "$led")"
L set "$repo#5" verify_owed false >/dev/null
check "once cleared it is quiet again" "false" "$(P | jq .changed)"
stop

fixture
R >/dev/null
sa_thread t-5 idle 4 1 /wt/5 feat/x-5 "Stopped."
R >/dev/null
watcher
out=$(P)
check "an escalate row is a change on its own" "true $repo#5" "$(jq -r '[.changed, .summary.escalate[0].key] | join(" ")' <<<"$out")"
stop

fixture
R >/dev/null
rm "$SA_FAKE/threads/t-5.json"
check "an error row is a change" true "$(P | jq .changed)"
L need "$repo#5" --action "Refresh skills#5 thread read" --reason fault --why "its thread read failed" --option "Refresh it" --option "Leave it" >/dev/null
R >/dev/null # the need raised and its block posted
check "an entry's error with its need recorded is not" false "$(P | jq .changed)"
sa_issue $repo 30 open
L wait "$repo#30" --reason r >/dev/null
R >/dev/null # the Waiting row posted; the row is ready on every answer from here
check "a ready waiting row and an escalate row that already has a need answer unchanged" "false 1" \
  "$(P | jq -r '.changed') $(R | jq '.ready | length')"
L unwait "$repo#30" >/dev/null; R >/dev/null
sa_issue $repo 30 open
L wait "$repo#31" --reason r >/dev/null
check "an error of a waiting row, which no entry carries, is" true "$(P | jq .changed)"
rm -f "$led"
check "a ledger that does not exist yet is quiet" false "$(P | jq .changed)"

# --- a failing reconcile is relayed --------------------------------------------
rm -f "$led"
printf 'not json\n' > "$led"
out=$(P 2>/dev/null); rc=$?
check_rc "an unreadable ledger exits 2" 2 "$rc"
check "with reconcile's own error" true "$(jq -e 'has("error")' <<<"$out" >/dev/null 2>&1 && echo true || echo false)"

# --- the flags reach reconcile -------------------------------------------------
fixture
R >/dev/null
sa_thread t-5 idle 1 0 /wt/5 feat/x-5 "Stopped after the tests."
R --stall-window 60 >/dev/null
L set "$repo#5" rest_since '"2020-01-01T00:00:00Z"' >/dev/null
out=$(P --stall-window 60)
check "--stall-window is passed on" "$repo#5 stall-window" "$(jq -r '.summary.stalled[] | "\(.key) \(.reason)"' <<<"$out")"
printf '{"active_repos":["%s"]}\n' "$repo" > "$tmp/fleet.json"
check "--fleet is passed on" 0 "$(P --fleet "$tmp/fleet.json" >/dev/null 2>&1; echo $?)"
check "a fleet file reconcile refuses is relayed as exit 2" 2 "$(printf 'x' > "$tmp/bad.json"; P --fleet "$tmp/bad.json" >/dev/null 2>&1; echo $?)"

finish
