# Shared by super-agent's need-thread tests (#1398), sourced after tests/lib.sh and
# tests/super-agent-fake.sh: the fake `t3` and `gh` on PATH, a ledger, posture file and fleet
# file under $tmp, and the helpers the cases read with. The clock is pinned with SA_NOW and
# TZ=UTC; Mon 2026-11-23 is a Monday, work hours 09:00-18:00.
#   fresh            an empty ledger with its own thread th-own (project proj-1)
#   need88, need55, offer41   one open need each (the first two blocking, 41 an offer)
#   away <from> <to> an away window on that Monday, `HH:MM`
#   th <id> <pending> <settled> [<last message>]   what the fake t3 answers for a thread
#   starts           how many `t3 thread start` calls the fake has logged
# shellcheck disable=SC2034,SC2154  # read by the sourcing tests
s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake"
export PATH="$tmp/bin:$PATH" SA_FAKE=$tmp/fake TZ=UTC XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
led=$tmp/ledger.json post=$tmp/posture.json fleet=$tmp/fleet.json ntlog=$tmp/need-threads.jsonl
repo=acme/widgets
export SA_NOW
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }
S() { bash "$s/status.sh" --ledger "$led" --fleet "$fleet" "$@"; }
NT() { bash "$s/need-thread.sh" --ledger "$led" --fleet "$fleet" "$@"; }
R() { bash "$s/reconcile.sh" --ledger "$led" --fleet "$fleet" | sed -n 1p; }
P() { bash "$s/posture.sh" --ledger "$led" --fleet "$fleet" "$@"; }
at() { date -d "$1" +%s; }
away() { jq -cn --argjson a "$(at "2026-11-23 $1")" --argjson u "$(at "2026-11-23 $2")" '{away: {since: $a, until: $u}}' > "$post"; }
starts() { cat "$SA_FAKE/calls" 2>/dev/null | grep -c '^t3 thread start'; }
fresh() {
  rm -rf "$led" "$led.lock" "$post" "$tmp/needs-alerts.jsonl" "$ntlog" "$SA_FAKE/calls" "$SA_FAKE/started"
  rm -f "$SA_FAKE"/threads/th-new-*.json
  printf '{}\n' > "$fleet"
  L self th-own >/dev/null
  sa_thread th-own running 1 0 /wt/own main
  jq -c '.thread.projectId = "proj-1"' "$SA_FAKE/threads/th-own.json" > "$SA_FAKE/threads/th-own.new" && mv "$SA_FAKE/threads/th-own.new" "$SA_FAKE/threads/th-own.json"
}
need88() { L need $repo#88 --action "Merge widgets#88 with 1 review finding open" --reason merge-gate --why "one finding is open" \
  --option "Merge it: the finding is minor" --option "Hold it: fix the finding first" >/dev/null; }
need55() { L need $repo#55 --action "Restart widgets#55 after 3 stalls" --reason no-owner-skill --why "it rested 3 times" \
  --option "Relaunch on Opus: a fresh thread" --option "Leave it resting" >/dev/null; }
offer41() { L need $repo#41 --action "Close widgets#41 as a duplicate of widgets#39" --reason ask-first --why "same loss" \
  --option "Close it: with a comment" --option "Leave it open" >/dev/null; }
th() {
  jq -c --argjson p "$2" --argjson s "$3" --arg t "${4:-}" '.thread.pendingRequestCount = $p | .thread.settled = $s
    | .messages = (if $t == "" then [] else [{role: "assistant", runId: "r", text: $t}] end)' "$SA_FAKE/threads/$1.json" > "$SA_FAKE/threads/$1.new" \
    && mv "$SA_FAKE/threads/$1.new" "$SA_FAKE/threads/$1.json"
}
# the need thread field of one need
nthread() { jq -c --arg k "$repo#$1" '.needs[] | select(.key == $k) | .need_thread' "$led"; }
