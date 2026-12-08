#!/usr/bin/env bash
# What the wake command starts and leaves behind: the watcher as a `systemd-run --user`
# unit (outside the thread's scope, which T3 stops when it parks the session), its
# output in a log beside the ledger; and a worktree launch recorded once T3 has created
# the thread's worktree, waiting a bounded time for its path.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
source tests/super-agent-wake-lib.sh

W() { wake_cmd 2>>"$tmp/err"; }
J() { sed -n 1p <<<"$out"; }
E() { J | jq -c --arg k "$1" '[(.summary.escalate // [])[] | select(.key == $k) | {reason, launch: .detail.launch}]'; }
fresh() { sa_stop_watcher "$led"; rm -f "$led.watch" "$led.watch.log"; reset; rm -rf "$SA_FAKE/started" "$SA_FAKE/late"; wake_fixture; open_entry; }
open_entry() {
  bash "$s/ledger.sh" --ledger "$led" add --repo acme/widgets --number 4 --thread t-4 --worktree /wt/4 --branch feat/x-4 --area src/four >/dev/null
  sa_thread t-4 running 1 0 /wt/4 feat/x-4; sa_pr acme/widgets feat/x-4 none; issue 4 "widgets: four" ready-for-agent S
}

# --- the watcher: a user unit, its output logged ------------------------------------
fresh
cp -R "$s" "$tmp/noisy"
printf '#!/usr/bin/env bash\necho "watch: noisy start" >&2\necho "env: ${T3CODE_THREAD_ID:-} ${GH_TOKEN:-} ${SA_UNFORWARDED:-}" >&2\nexec bash %q/watch.sh "$@"\n' "$s" > "$tmp/noisy/watch.sh"
out=$(s=$tmp/noisy T3CODE_THREAD_ID=th-own GH_TOKEN=tok SA_UNFORWARDED=leak W)
check "the watcher starts as a systemd-run --user unit" 1 "$(grep -c '^systemd-run --user .*watch\.sh --ledger ' "$SA_FAKE/calls")"
check "and runs" yes "$(watcher_runs)"
check "what the watcher writes to stderr lands in the log beside the ledger" 1 "$(grep -c '^watch: noisy start$' "$led.watch.log" 2>/dev/null)"
check "the unit gets the thread id and gh token the watcher reads, and no other caller variable" "env: th-own tok " \
  "$(grep '^env: ' "$led.watch.log" 2>/dev/null)"

# --- record waits for the worktree T3 creates after start ----------------------------
fresh
out=$(SA_T3_WORKTREE_AFTER=3 W)
check "a worktree path that shows on the third read is recorded" "$SA_FAKE/wt/feat/add-a-gadget-9" \
  "$(jq -r '.entries["acme/widgets#9"].worktree' "$led")"
check "with no escalate row" '[]' "$(E acme/widgets#9)"
check "and the launch is acted on" 1 "$(J | jq '.acted.launched | length')"

fresh
start=$SECONDS
out=$(SA_T3_WORKTREE_AFTER=never SA_WORKTREE_WAIT=2 W)
check "a worktree that never shows is record-failed after the bound" '[{"reason":"launch","launch":"record-failed"}]' "$(E acme/widgets#9)"
check "without hanging" yes "$([ $((SECONDS - start)) -lt 30 ] && echo yes)"

fresh
for v in ten 99999999999999999999; do
  out=$(SA_WORKTREE_WAIT=$v W); rc=$?
  check "a wait of $v is refused by name" "2 SA_WORKTREE_WAIT must be a whole number of seconds below 10000" \
    "$rc $(J | jq -r .error)"
done

sa_stop_watcher "$led"
finish
