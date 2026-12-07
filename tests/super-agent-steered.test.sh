#!/usr/bin/env bash
# An owner-steered thread (#1381): the newest message from outside the thread is the
# owner's, newer than the entry's `held_since`. `owner-read.sh` reads the author out of a
# `t3_thread_read` (`owner_at`), and `reconcile --reads` marks the entry `steered`:
# its stalls are 0 and no `stalled` row, no nudge, and after the stall window at rest
# one `owner-steered` escalate row asks "watch or take?". A message from the super
# agent (`createdBy: agent`) as the newest one clears the mark. The status block's
# Running row ends `(you spoke last)`. The clock is pinned through SA_NOW. Fake
# `t3` and `gh` are on PATH.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'sa_stop_watcher "$led"; rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake" "$tmp/reads"
export PATH="$tmp/bin:$PATH" SA_FAKE=$tmp/fake XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
led=$tmp/ledger.json
repo=acme/widgets
key=$repo#1
t0=1795000000 # 2026-11-18T11:06:40Z
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }
R() { SA_NOW=$1 bash "$s/reconcile.sh" --ledger "$led" --reads "$tmp/reads" | sed -n 1p; }
# read_of <author of the newest user message> <its updatedAt>: a t3_thread_read of th-1
read_of() {
  jq -cn --arg by "$1" --arg at "$2" '
    {thread: {threadId: "th-1", status: "idle", runCount: 1, pendingRequestCount: 0, worktreePath: "/wt/1", branch: "feat/x-1", updatedAt: $at},
     items: [{position: 1, type: "user_message", createdBy: "agent", text: "/ship-run 1", updatedAt: "2026-11-10T09:00:00.000Z"},
             {position: 2, type: "assistant_message", createdBy: "agent", text: "working", updatedAt: "2026-11-10T09:30:00.000Z"},
             {position: 3, type: "user_message", createdBy: $by, text: "try the other way", updatedAt: $at}],
     hasMore: false}' > "$tmp/read.json"
}

# --- owner-read.sh reads who spoke last ---------------------------------------------------------------
read_of user 2026-11-18T10:00:00.000Z
out=$(bash "$s/owner-read.sh" "$tmp/read.json" --dir "$tmp/reads"); rc=$?
check "the owner read of a thread whose newest user message the owner typed names its time" "0 2026-11-18T10:00:00.000Z" "$rc $(jq -r .owner_at "$tmp/reads/th-1.json")"
read_of agent 2026-11-18T10:00:00.000Z; bash "$s/owner-read.sh" "$tmp/read.json" --dir "$tmp/reads" >/dev/null
check "a super agent send as the newest message leaves owner_at null" null "$(jq -r .owner_at "$tmp/reads/th-1.json")"
read_of system 2026-11-18T10:00:00.000Z; bash "$s/owner-read.sh" "$tmp/read.json" --dir "$tmp/reads" >/dev/null
check "so does a system message" null "$(jq -r .owner_at "$tmp/reads/th-1.json")"

# --- reconcile marks it steered, counts no stall, then asks once per window ---------------------------
L add --repo $repo --number 1 --thread th-1 --worktree /wt/1 --branch feat/x-1 >/dev/null
L set $key launched_at '"2026-11-10T09:00:00Z"' >/dev/null
L set $key stalls 2 >/dev/null
sa_pr $repo feat/x-1 none; sa_issue $repo 1 open
sa_thread th-1 idle 1 0 /wt/1 feat/x-1
read_of user 2026-11-18T10:00:00.000Z; bash "$s/owner-read.sh" "$tmp/read.json" --dir "$tmp/reads" >/dev/null
out=$(R $t0)
check "the entry is steered and its stalls are reset to 0" "true 0" "$(L get $key | jq -r '"\(.steered) \(.stalls)"')"
check "no stalled row, no escalate row on the first look" "0 0" "$(jq -r '"\(.stalled | length) \(.escalate | length)"' <<<"$out")"
sa_thread th-1 idle 2 0 /wt/1 feat/x-1
out=$(R $((t0 + 500)))
check "a run that ended inside the window counts no stall either" "0 0 0" "$(jq -r '"\(.stalled | length) \(.entries[0].stalls) \(.escalate | length)"' <<<"$out")"
out=$(R $((t0 + 1000)))
check "past the stall window at rest: an owner-steered row, never a nudge" '[{"key":"acme/widgets#1","reason":"owner-steered"}] 0' \
  "$(jq -c '[.escalate[] | {key, reason}]' <<<"$out") $(jq '.stalled | length' <<<"$out")"
check "and the row asks watch or take" "at rest after your message: watch or take?" "$(jq -r '.escalate[0].detail' <<<"$out")"
check "the row prints on every wake until its need is recorded" "1 1" \
  "$(R $((t0 + 1100)) | jq '.escalate | length') $(R $((t0 + 2000)) | jq '.escalate | length')"
W() { SA_NOW=$1 bash "$s/watch.sh" --ledger "$led" --interval 1 --recheck 0 --timeout 2 --stall-window 60 | sed -n 1p | jq -r '"\(.key // "null") \(.event)"'; }
check "the watcher stays quiet right after a reconcile asked, up to the last second of the window" "null timeout" "$(W $((t0 + 2000)))"
check "so a window gives one wake: quiet at 59 seconds after the ask" "null timeout" "$(W $((t0 + 2059)))"
check "and the stall-window wake comes at 60 seconds after it" "$key stall-window" "$(W $((t0 + 2060)))"
sa_thread th-1 idle 2 0 /wt/1 feat/x-1 "$(printf 'ship 0.68.0\nUnmet criteria: none')"
R $((t0 + 2100)) >/dev/null
check "at a merge gate a steered entry has no rest to time: the watcher raises no stall-window" "null timeout" "$(W $((t0 + 2200)))"
sa_thread th-1 idle 2 0 /wt/1 feat/x-1
R $((t0 + 2300)) >/dev/null
L need $key --action "Ask widgets#1 watch or take" --reason owner-steered --why w --option Watch --option Take >/dev/null
check "a recorded need silences the row" 0 "$(R $((t0 + 3000)) | jq '[.escalate[] | select(.reason == "owner-steered")] | length')"
check "and the watcher's wake: nothing to report" "null timeout" \
  "$(bash "$s/watch.sh" --ledger "$led" --interval 1 --recheck 0 --timeout 2 --stall-window 60 | sed -n 1p | jq -r '"\(.key // "null") \(.event)"')"
L unneed $key >/dev/null

# --- the status block says the owner spoke last ----------------------------------------------------------
sa_stage "$led" $key running; L set $key observed '{"gate":false,"pr":{"number":5,"state":"open"}}' >/dev/null
out=$(SA_NOW=$t0 bash "$s/status.sh" --ledger "$led" --digest)
check "a steered entry's Running row ends (you spoke last)" 1 "$(jq -r .block <<<"$out" | grep -c '^Running.*widgets#1.*(you spoke last)$')"

# --- the super agent's own message is the newest: the mark clears ------------------------------------------
read_of agent 2026-11-18T12:00:00.000Z; bash "$s/owner-read.sh" "$tmp/read.json" --dir "$tmp/reads" >/dev/null
sa_thread th-1 idle 2 0 /wt/1 feat/x-1; sa_stage "$led" $key at-rest
R $((t0 + 4000)) >/dev/null
check "no owner message from outside the thread: no longer steered" false "$(L get $key | jq -r .steered)"
out=$(SA_NOW=$t0 bash "$s/status.sh" --ledger "$led" --digest)
check "and the Running row loses its mark" 0 "$(jq -r .block <<<"$out" | grep -c 'you spoke last')"
# a message the owner sent before the adoption is not steering it
read_of user 2026-11-18T10:00:00.000Z; bash "$s/owner-read.sh" "$tmp/read.json" --dir "$tmp/reads" >/dev/null
L set $key held_since '"2026-11-18T10:30:00Z"' >/dev/null
R $((t0 + 5000)) >/dev/null
check "a thread whose owner message is older than held_since is not steered" false "$(L get $key | jq -r .steered)"

# --- a page with no user message does not clear the mark (#1381 review S5) ------------------------
L set $key held_since '"2026-11-10T09:00:00Z"' >/dev/null
read_of user 2026-11-18T10:00:00.000Z; bash "$s/owner-read.sh" "$tmp/read.json" --dir "$tmp/reads" >/dev/null
sa_stage "$led" $key at-rest; R $((t0 + 6000)) >/dev/null
jq -cn '{thread: {threadId: "th-1", status: "idle", runCount: 2, pendingRequestCount: 0, worktreePath: "/wt/1", branch: "feat/x-1"},
  items: [{position: 8, type: "assistant_message", createdBy: "agent", text: "a"}, {position: 9, type: "assistant_message", createdBy: "agent", text: "b"}],
  hasMore: true}' > "$tmp/nouser.json"
bash "$s/owner-read.sh" "$tmp/nouser.json" --dir "$tmp/reads" >/dev/null; rc=$?
check "a page with no user message writes no owner_at: unknown, not 'the agent spoke last'" "0 false" "$rc $(jq -r 'has("owner_at")' "$tmp/reads/th-1.json")"
R $((t0 + 7000)) >/dev/null
check "so the steered mark it finds stays" true "$(L get $key | jq -r .steered)"

# --- a steered thread at a clean merge gate raises no row ---------------------------------------------
read_of user 2026-11-18T10:00:00.000Z; bash "$s/owner-read.sh" "$tmp/read.json" --dir "$tmp/reads" >/dev/null
sa_thread th-1 idle 2 0 /wt/1 feat/x-1 "$(printf 'ship 0.68.0\nUnmet criteria: none')"
R $((t0 + 8000)) >/dev/null
out=$(R $((t0 + 20000)))
check "at a merge-gate summary the owner-steered row stays out" "0 true" \
  "$(jq '[.escalate[] | select(.reason == "owner-steered")] | length' <<<"$out") $(L get $key | jq -r .steered)"

# --- owner-read.sh: a read of any size is enough for the owner mark -------------------------------
read_of user 2026-11-18T10:00:00.000Z
jq -c '.items[1].textTruncated = true' "$tmp/read.json" > "$tmp/trunc.json"
out=$(bash "$s/owner-read.sh" "$tmp/trunc.json" --dir "$tmp/own"); rc=$?
check "a truncated last assistant message still gives the owner mark" "0 2026-11-18T10:00:00.000Z" "$rc $(jq -r .owner_at "$tmp/own/th-1.json")"
check "and answers the thread's real status, not the string null" "idle" "$(jq -r .status <<<"$out")"
check "the file holds the thread id and the mark alone" '["owner_at","thread"]' "$(jq -c 'keys' "$tmp/own/th-1.json")"

# --- the wake command takes --reads and gives it to reconcile -----------------------------------------------
L set $key steered false >/dev/null; sa_thread th-1 idle 2 0 /wt/1 feat/x-1; sa_stage "$led" $key at-rest
bash "$s/wake.sh" --ledger "$led" --reads "$tmp/own" >/dev/null
check "wake --reads marks the steered entry as reconcile does" true "$(L get $key | jq -r .steered)"

finish
