#!/usr/bin/env bash
# super-agent's `scorecard review`: `codex_reviews.landed`, the share of the week's merged
# PRs Codex landed a round on, read from a faked GitHub search (the other Codex numbers:
# super-agent-scorecard-review.test.sh).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh

source tests/super-agent-scorecard-review-lib.sh
dir=$(dirname "$led")
week 0 > "$card"
jq -n '{}' > "$tmp/cx.json"

# --- Codex reviews landed on the week's merged PRs (#1442): one GraphQL search per repo the sources name ---
mkdir -p "$SA_FAKE/gh"
pr() { # <number> <changed lines> <merged at> <reviews: logins, comma-separated> <comments: JSON array of {author, body}> [comments in all]
  jq -cn --argjson n "$1" --argjson l "$2" --arg at "$3" --arg rv "$4" --argjson cm "$5" --argjson all "${6:-null}" \
    '{number: $n, mergedAt: $at, additions: ($l - 10), deletions: 10, repository: {nameWithOwner: "o/r"},
      reviews: {nodes: [$rv | splits(",") | select(. != "") | {author: {login: .}}]},
      comments: {nodes: [$cm[] | {author: {login: .a}, body: .b}]}}
    | .reviews.totalCount = (.reviews.nodes | length) | .comments.totalCount = ($all // (.comments.nodes | length))'
}
cx=chatgpt-codex-connector
clean='[{"a":"'$cx'","b":"<!-- codex-review-receipt:v1 -->\n\nCodex Review: Didn'"'"'t find any major issues. Nice work."}]'
status='[{"a":"'$cx'","b":"<!-- codex-pull-request-review-summary -->\n**Code Review** | Completed"}]'
refusal='[{"a":"'$cx'","b":"You have reached your Codex usage limits for code reviews."}]'
quoted='[{"a":"Gharib89","b":"Codex Review: Didn'"'"'t find any major issues."}]'
page() { # <nodes> <more|last> [matches in all, default the page's nodes]
  jq -cn --argjson n "$(jq -sc . <<<"$1")" --arg more "$2" --argjson all "${3:-null}" \
    '{data: {search: {issueCount: ($all // ($n | length)), pageInfo: {hasNextPage: ($more == "more"), endCursor: "c"}, nodes: $n}}}'
}
LV() { CV 2>/dev/null | jq -c .codex_reviews.landed; }
{ page "$(pr 1 300 2026-11-10T10:00:00Z "$cx,claude" '[]'; pr 2 270 2026-11-11T10:00:00Z claude "$clean"; pr 3 400 2026-11-12T10:00:00Z '' "$status")" more 8
  page "$(pr 4 500 2026-11-13T10:00:00Z '' "$refusal"; pr 5 100 2026-11-14T10:00:00Z '' '[]'; pr 6 20 2026-11-15T23:00:00Z "${cx}[bot]" '[]'
    pr 7 300 2026-11-16T01:00:00Z "$cx" '[]'; pr 8 269 2026-11-09T00:00:00Z '' "$quoted"; pr 1 300 2026-11-10T10:00:00Z "$cx" '[]')" last 8
} > "$SA_FAKE/gh/graphql"
{ ck 2026-11-10T10:00:00Z o/r 1 large request; } > "$dir/review-checks.jsonl"; : > "$SA_FAKE/calls"
check "the landed share is the share of the week's merged PRs with a Codex review or a clean-round comment, by size (status, refusal and quoted comments are no round; a PR merged after the week is not read)" \
  '{"large":0.5,"small":0.333}' "$(LV)"
check "the repos read are the ones the sources name, over the week's merged dates" 1 \
  "$(grep -c 'gh api graphql.*q=repo:o/r is:pr is:merged merged:2026-11-08..2026-11-16' "$SA_FAKE/calls")"
page "$(pr 5 100 2026-11-14T10:00:00Z '' '[]')" last > "$SA_FAKE/gh/graphql"
check "a size with no merged PR is null" '{"large":null,"small":0}' "$(LV)"
page "$(pr 9 300 2026-11-10T10:00:00Z "$cx" '[]')" last 1001 > "$SA_FAKE/gh/graphql"
check "a search matching more PRs than it returns (GitHub stops at 1,000) is a failed read" null "$(LV)"
sa_gh_fail graphql 1
check "a failed host read is null, never 0" null "$(LV)"
rm -f "$SA_FAKE/gh/graphql"
check "so is a repo the host does not answer for" null "$(LV)"
page "$(pr 9 300 2026-11-10T10:00:00Z '' '[]' 150)" last > "$SA_FAKE/gh/graphql"
check "a PR with more than 100 comments and no round among the first 100 is a failed read" null "$(LV)"
page "$(pr 9 300 2026-11-10T10:00:00Z "$cx" '[]' 150)" last > "$SA_FAKE/gh/graphql"
check "but one with a round among them is read" '{"large":1,"small":null}' "$(LV)"
page "$(pr 9 300 2026-11-10T10:00:00Z "$cx" '[]'; pr 10 300 2026-11-16T01:00:00Z '' '[]' 150)" last > "$SA_FAKE/gh/graphql"
check "a PR merged outside the week is not read, so its comments past 100 cost nothing" '{"large":1,"small":null}' "$(LV)"
page "$(pr 9 300 2026-11-10T10:00:00Z "$cx" '[]')" last 1001 > "$SA_FAKE/gh/graphql"
check "a failed read names its repo and reason on stderr" 'landed: o/r: search capped at 1000 results' "$(CV 2>&1 >/dev/null)"
rm -f "$SA_FAKE/gh/graphql"
check "a repo the host does not answer for names the host's error" 1 "$(CV 2>&1 >/dev/null | grep -c '^landed: o/r: .')"
page "$(pr 9 300 2026-11-10T10:00:00Z "$cx" '[]')" last > "$SA_FAKE/gh/graphql"
# The other sources: the ledger's entries and its archive rows updated in or after the week, in any case.
rm -f "$dir/review-checks.jsonl"; cp "$led" "$tmp/led.bak"
jq '.entries["A/B#3"] = (.entries["A/B#3"] // {}) + {repo: "A/B", number: 3}' "$tmp/led.bak" > "$led"
printf '%s\n' '{"repo":"O/R","updated_at":"2026-11-12T10:00:00Z"}' '{"repo":"o/old","updated_at":"2026-10-01T10:00:00Z"}' > "$led.archive.jsonl"
: > "$SA_FAKE/calls"; LV >/dev/null
check "the ledger's entries and the week's archive rows name repos, each read once whatever its case" 'repo:a/b repo:o/r' \
  "$(grep -o 'q=repo:[^ ]*' "$SA_FAKE/calls" | sed 's/^q=//' | tr '\n' ' ' | sed 's/ $//')"
sa_gh_fail graphql 1
check "one repo of several failing makes the whole number null" null "$(LV)"
cp "$tmp/led.bak" "$led"; rm -f "$led.archive.jsonl"
rm -f "$dir/review-checks.jsonl"; : > "$SA_FAKE/calls"
check "with no repo named by the ledger or the review checks there is nothing to read: null, and no host call" 'null 0' \
  "$(echo "$(LV) $(grep -c graphql "$SA_FAKE/calls")")"
# The clean-round predicate and the login rule are ship-run's (lib/jq.sh); super-agent carries them verbatim.
def() { grep -hA"$2" -F "$1" "$3" | sed "s/^[a-zA-Z_ ]*='//; s/^ *//; s/'\$//"; } # <def> <lines after> <file>
for d in 'def norm:,0' 'def first_prose_line:,1' 'def is_clean:,0'; do
  check "super-agent's ${d%,*} is ship-run's" "$(def "${d%,*}" "${d#*,}" skills/ship-run/scripts/lib/jq.sh)" "$(def "${d%,*}" "${d#*,}" "$s/lib/codex.sh")"
done

finish
