#!/usr/bin/env bash
# super-agent's `reconcile` waiting list (the owner's queue), driven through its command
# line over fake `t3` and `gh` on PATH (tests/super-agent-fake.sh): which rows are ready,
# which are dropped, the ship cap, and the unreadable issue, blocker and blocked_by reads.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake"
export PATH="$tmp/bin:$PATH" SA_FAKE=$tmp/fake XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
led=$tmp/ledger.json
repo=Gharib89/skills
R() { bash "$s/reconcile.sh" --ledger "$led" "$@" | sed -n 1p; }
L() { bash "$s/ledger.sh" --ledger "$led" "$@"; }

# fixture: tickets 5 and 6, just launched, each with a running thread, no PR and
# an open issue
fixture() {
  rm -f "$led" "$SA_FAKE/calls"
  for n in 5 6; do
    L add --repo $repo --number $n --thread "t-$n" --worktree "/wt/$n" --branch "feat/x-$n" >/dev/null
    sa_thread "t-$n" running 1 0 "/wt/$n" "feat/x-$n"
    sa_pr $repo "feat/x-$n" none
    sa_issue $repo "$n" open
  done
}

# --- the owner's queue: ready rows and dropped rows ------------------------------
# 5 runs, 6 has merged and its thread is at rest; waiting rows follow.
fleet=$tmp/fleet.json
printf '{"repos":{"Gharib89/skills":{"max_ships":4},"Gharib89/capped":{"max_ships":1}}}\n' > "$fleet"
queue() {
  fixture
  sa_pr $repo feat/x-6 merged; sa_thread t-6 idle 1 0 /wt/6 feat/x-6
  for n in 10 11 12 13 14 15; do sa_issue $repo $n open; done
  sa_issue $repo 13 closed
  sa_issue $repo 99 closed
  L wait $repo#10 --reason r --order 1 --after $repo#5 >/dev/null
  L wait $repo#11 --reason r --order 3 >/dev/null
  L wait $repo#12 --reason r --order 2 --after $repo#6 >/dev/null
  L wait $repo#13 --reason r --order 4 >/dev/null
  L wait $repo#14 --reason r --after $repo#99 >/dev/null
}
queue
out=$(R --fleet "$fleet")
check "ready lists the rows whose blocker merged or that have none, in order" "$repo#12 $repo#11 $repo#14" \
  "$(jq -r '[.ready[].key] | join(" ")' <<<"$out")"
check "a row whose blocker is still open is not ready" false "$(jq --arg k "$repo#10" '[.ready[].key] | index($k) != null' <<<"$out")"
check "a blocker with no ledger entry counts as merged once its issue is closed" true "$(jq --arg k "$repo#14" '[.ready[].key] | index($k) != null' <<<"$out")"
check "a ready row carries its order and blocker" '{"key":"Gharib89/skills#12","order":2,"after":"Gharib89/skills#6"}' "$(jq -c '.ready[0] | {key, order, after}' <<<"$out")"
check "a waiting row whose issue closed is dropped and named" "$repo#13 issue-closed" "$(jq -r '.dropped[] | "\(.key) \(.reason)"' <<<"$out")"
check "and its row is gone from the ledger" "$repo#10 $repo#12 $repo#11 $repo#14" "$(L list | jq -r '[.waiting[].key] | join(" ")')"
check "a row that is not ready stays on the list" true "$(L list | jq --arg k "$repo#10" '[.waiting[].key] | index($k) != null')"

# the cap: open tickets of the repo, and the ready rows ahead, fill it
printf '{"repos":{"Gharib89/skills":{"max_ships":2}}}\n' > "$fleet"
queue
out=$(R --fleet "$fleet")
check "a repo with one open ticket and a cap of two has one ready row" "$repo#12" "$(jq -r '[.ready[].key] | join(" ")' <<<"$out")"
printf '{"repos":{"Gharib89/skills":{"max_ships":1}}}\n' > "$fleet"
queue
out=$(R --fleet "$fleet")
check "a repo at its cap has no ready row" "[]" "$(jq -c '[.ready[].key]' <<<"$out")"
check "and its rows wait on the list" true "$(L list | jq --arg k "$repo#11" '[.waiting[].key] | index($k) != null')"
queue
out=$(R)
check "with no fleet file the cap is the default of 3, one slot taken by the open ticket" "$repo#12 $repo#11" "$(jq -r '[.ready[].key] | join(" ")' <<<"$out")"

# an unreadable issue keeps its row and is reported
queue
sa_gh_fail "/issues/11" 2
out=$(R --fleet "$fleet")
check "a waiting row whose issue cannot be read is reported and kept" "$repo#11 issue-unreadable" "$(jq -r '.errors[] | select(.key == "'"$repo#11"'") | "\(.key) \(.kind)"' <<<"$out")"
check "and is not ready" false "$(jq --arg k "$repo#11" '[.ready[].key] | index($k) != null' <<<"$out")"
rm -f "$SA_FAKE/gh-fail"

# a blocker that cannot be read: the row stays, the error names the blocker
queue
L wait $repo#15 --reason r --after $repo#98 >/dev/null
sa_gh_fail "/issues/98" 2
out=$(R --fleet "$fleet")
check "a waiting row whose blocker cannot be read is reported under the row, naming the blocker" "$repo#15 issue-unreadable $repo#98" "$(jq -r '.errors[] | select(.key == "'"$repo#15"'") | "\(.key) \(.kind) \(.detail.key)"' <<<"$out")"
check "and is not ready" false "$(jq --arg k "$repo#15" '[.ready[].key] | index($k) != null' <<<"$out")"
rm -f "$SA_FAKE/gh-fail"
# a blocker closed as not planned never merged
sa_issue $repo 97 closed
f="$SA_FAKE/gh/$(printf '%s' "repos/$repo/issues/97" | sed 's/[^A-Za-z0-9._-]/_/g')"
jq -c '. + {state_reason: "not_planned"}' "$f" > "$f.new" && mv "$f.new" "$f"
L wait $repo#15 --reason r --after $repo#97 >/dev/null
out=$(R)
check "a blocker closed as not planned keeps its row waiting" false "$(jq --arg k "$repo#15" '[.ready[].key] | index($k) != null' <<<"$out")"

# GitHub's own open blocked_by edges hold a row with no --after (#1444)
queue
bl() { jq -cn --arg s "$2" --argjson n "$1" '{number: $n, state: $s, repository_url: "https://api.github.com/repos/Gharib89/skills"}'; }
sa_issue $repo 11 open ready-for-agent
sa_route "repos/$repo/issues/11/dependencies/blocked_by?per_page=100" "[$(bl 30 open)]"
out=$(R)
check "a waiting row with an open GitHub blocker is not ready, and stays on the list" "false true" \
  "$(jq --arg k "$repo#11" '[.ready[].key] | index($k) != null' <<<"$out") $(L list | jq --arg k "$repo#11" '[.waiting[].key] | index($k) != null')"
sa_route "repos/$repo/issues/11/dependencies/blocked_by?per_page=100" "[$(bl 30 closed)]"
out=$(R)
check "the same row with its blocker closed is ready" true "$(jq --arg k "$repo#11" '[.ready[].key] | index($k) != null' <<<"$out")"
# `gh --paginate` prints one array per page: an open blocker on page 2 still holds the row
sa_route "repos/$repo/issues/11/dependencies/blocked_by?per_page=100" "[$(bl 30 closed)][$(bl 31 open)]"
out=$(R)
check "an open blocker on a second page holds the row" false "$(jq --arg k "$repo#11" '[.ready[].key] | index($k) != null' <<<"$out")"
# launch holds only a ship, so a triage row's blocking edges do not hold it either
sa_issue $repo 11 open needs-triage
sa_route "repos/$repo/issues/11/dependencies/blocked_by?per_page=100" "[$(bl 30 open)]"
out=$(R)
check "a triage row with an open GitHub blocker is still ready, as launch would start it" true "$(jq --arg k "$repo#11" '[.ready[].key] | index($k) != null' <<<"$out")"
sa_issue $repo 11 open ready-for-agent
sa_route "repos/$repo/issues/11/dependencies/blocked_by?per_page=100" "[]"
queue
sa_issue $repo 11 open ready-for-agent
sa_gh_fail "issues/11/dependencies" 2
out=$(R)
check "a failed blocked_by read keeps the row, not ready, with an issue-unreadable error" "$repo#11 issue-unreadable false" \
  "$(jq -r '.errors[] | select(.key == "'"$repo#11"'") | "\(.key) \(.kind)"' <<<"$out") $(jq --arg k "$repo#11" '[.ready[].key] | index($k) != null' <<<"$out")"
rm -f "$SA_FAKE/gh-fail"
# a partial read is no verdict: an issue with no labels array, or a blocker with no state
sa_route "repos/$repo/issues/11" '{"number":11,"state":"open"}'
check "a waiting row whose issue lacks its labels is unreadable, not ready" "$repo#11 issue-unreadable false" \
  "$(out=$(R); jq -r '.errors[] | select(.key == "'"$repo#11"'") | "\(.key) \(.kind)"' <<<"$out") $(jq --arg k "$repo#11" '[.ready[].key] | index($k) != null' <<<"$out")"
sa_issue $repo 11 open ready-for-agent
sa_route "repos/$repo/issues/11/dependencies/blocked_by?per_page=100" '[{"number":30}]'
check "a blocker listed with no state is unreadable, not ready" "$repo#11 issue-unreadable false" \
  "$(out=$(R); jq -r '.errors[] | select(.key == "'"$repo#11"'") | "\(.key) \(.kind)"' <<<"$out") $(jq --arg k "$repo#11" '[.ready[].key] | index($k) != null' <<<"$out")"
sa_route "repos/$repo/issues/11/dependencies/blocked_by?per_page=100" "[]"

# a fleet file with a max_ships that is no whole number is refused by name
printf '{"repos":{"Gharib89/skills":{"max_ships":"two"}}}\n' > "$tmp/badfleet.json"
out=$(R --fleet "$tmp/badfleet.json" 2>/dev/null); rc=$?
check_rc "a max_ships that is no whole number exits 2" 2 "$rc"
check "and names the field" true "$(jq -r '.error | contains("max_ships")' <<<"$out")"
printf '{"repos":{"Gharib89/skills":{"max_ships":0}}}\n' > "$tmp/badfleet.json"
out=$(R --fleet "$tmp/badfleet.json" 2>/dev/null); rc=$?
check_rc "a max_ships of 0 exits 2" 2 "$rc"
check "and names the field" true "$(jq -r '.error | contains("max_ships")' <<<"$out")"

# a ledger with waiting rows and no open entry is still read
rm -f "$led"
sa_issue $repo 20 open; sa_issue $repo 21 closed
L wait $repo#20 --reason r >/dev/null; L wait $repo#21 --reason r >/dev/null
out=$(R)
check "an empty ledger of entries still answers its waiting rows" "$repo#20 $repo#21" "$(jq -r '[.ready[].key, .dropped[].key] | join(" ")' <<<"$out")"

finish
