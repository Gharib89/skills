#!/usr/bin/env bash
# Replay: one pull request with a very long body stopped every super-agent wake
# (reported 31 Dec 2026, issue #1746). Its `pulls?head=` answer was 142,606 bytes, and
# `sa_pr_of` passed it whole to jq as one argument, past Linux's cap of 128 KiB
# (MAX_ARG_STRLEN): jq said "Argument list too long", `reconcile` ended on
# "cannot update ledger.json", and no entry was read. The incident version is
# super-agent 0.72.0, the scripts at 5193096b. Fixed: only the fields read
# are passed on, a pull request that cannot be read is its own entry's error, and
# the issue reads of the same shape (`unqueued`, `parents_done`, `intake`) hold too.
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
led=$tmp/ledger.json fleet=$tmp/fleet.json
repo=Gharib89/skills
R() { out=$(bash "$s/reconcile.sh" --ledger "$led" "$@" 2>"$tmp/err"); rc=$?; out=${out%%$'\n'*}; }
pulls_file() { sa_route_file "$(sa_pulls_endpoint $repo "$1")"; }
# big <file> <jq path>: give the object at that path of an answer a 140,000 byte body
big() { jq -c "$2"' |= (.body = ("x" * 140000))' "$1" > "$1.new" && mv "$1.new" "$1"; }
fixture() { # tickets 5 and 6, each with a running thread and an open issue
  rm -f "$led"
  for n in 5 6; do
    bash "$s/ledger.sh" --ledger "$led" add --repo $repo --number $n --thread "t-$n" --worktree "/wt/$n" --branch "feat/x-$n" >/dev/null
    sa_thread "t-$n" running 1 0 "/wt/$n" "feat/x-$n"
    sa_pr $repo "feat/x-$n" none
    sa_issue $repo "$n" open
  done
}

# --- a pull request ------------------------------------------------------------
fixture; sa_pr $repo feat/x-5 open; big "$(pulls_file feat/x-5)" '.[0]'
check "the pull request answer is over 128 KiB" true "$([ "$(wc -c < "$(pulls_file feat/x-5)")" -gt 131072 ] && echo true)"
R
check_rc "a pull request over 128 KiB reconciles" 0 "$rc"
check "its entry and the other are both read" "$repo#5 7 open, $repo#6 null none" \
  "$(jq -r '[.entries[] | "\(.key) \(.observed.pr.number) \(.observed.pr.state)"] | join(", ")' <<<"$out")"
check "with no error and nothing on stderr" "[] " "$(jq -c .errors <<<"$out") $(cat "$tmp/err")"

# an answer jq cannot read as a pull request: an array, so the list check passes
fixture; printf '["no pull request"]\n' > "$(pulls_file feat/x-5)"
R
check_rc "a malformed pull request reconciles" 0 "$rc"
check "it is its own entry's error" "$repo#5 pr-unreadable {\"repo\":\"$repo\",\"branch\":\"feat/x-5\"}" \
  "$(jq -r '.errors[] | "\(.key) \(.kind) \(.detail | tojson)"' <<<"$out")"
check "and the other entry is still read and written" "$repo#6 running" \
  "$(jq -r '[.entries[] | "\(.key) \(.stage)"] | join(", ")' <<<"$out")"
check "in the ledger too" "pr-unreadable running" \
  "$(jq -r --arg k "$repo#" '"\(.entries[$k + "5"].error) \(.entries[$k + "6"].stage)"' "$led")"

# --- an issue ------------------------------------------------------------------
fixture; printf '{"active_repos":["%s"]}\n' $repo > "$fleet"
new="repos/$repo/issues?state=open&sort=created&direction=desc&per_page=100"
sa_route "$new" '[{"number":9,"title":"Long","created_at":"2099-01-01T00:00:00Z"}]'; big "$(sa_route_file "$new")" '.[0]'
sa_route "repos/$repo/issues/9/comments?per_page=100" '[]'
R --fleet "$fleet"
check "a new issue over 128 KiB is offered as unqueued" '[{"key":"'$repo'#9","title":"Long","created_at":"2099-01-01T00:00:00Z"}]' "$(jq -c .unqueued <<<"$out")"

fixture; sa_pr $repo feat/x-5 merged; sa_thread t-5 idle 2 0 /wt/5 feat/x-5
sa_route "repos/$repo/issues/5" '{"number":5,"state":"closed","labels":[],"parent_issue_url":"https://api.github.com/repos/'$repo'/issues/100"}'
sa_route "repos/$repo/issues/100" '{"number":100,"title":"spec","state":"open","sub_issues_summary":{"total":1,"completed":1}}'
big "$(sa_route_file "repos/$repo/issues/100")" .
R
check "a parent issue over 128 KiB is offered" '[{"key":"'$repo'#100","title":"spec","sub_issues":1}]' "$(jq -c .parents_done <<<"$out")"

ready="repos/$repo/issues?state=open&labels=ready-for-agent&per_page=100"
sa_route user '{"login":"octo"}'; printf '{"machines":{"alpha":{}},"active_repos":["%s"]}\n' $repo > "$fleet"
sa_route "$ready" '[{"number":8,"title":"Free","labels":[{"name":"M"}]},{"number":9,"title":"Held up","labels":[]}]'
big "$(sa_route_file "$ready")" '.[0]'; big "$(sa_route_file "$ready")" '.[1]'
for n in 8 9; do sa_route "repos/$repo/issues/$n/comments" '[]'; done
sa_route "repos/$repo/issues/9/dependencies/blocked_by?per_page=100" '[{"number":4,"state":"open","repository_url":"https://api.github.com/repos/'$repo'","html_url":"https://github.com/'$repo'/issues/4"}]'
out=$(bash "$s/intake.sh" --fleet "$fleet" --ledger "$led" --machine alpha --thread th-a --now 2026-11-06T12:00:00Z 2>/dev/null)
check "intake offers a ready issue over 128 KiB" '[{"key":"'$repo'#8","title":"Free","labels":["M"]}]' "$(jq -c .offer <<<"$out")"
check "and names a blocked one" "$repo#9 Held up" "$(jq -r '.blocked[] | "\(.key) \(.title)"' <<<"$out")"

finish
