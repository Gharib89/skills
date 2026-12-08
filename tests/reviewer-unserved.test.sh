#!/usr/bin/env bash
# A comment-triggered reviewer (native Codex) answers only an account that has
# its own reviewer account connected to the host; any other account's request
# draws a refusal reply and no review (#1586). A block's `Unserved-reply:` is a
# phrase of that refusal. Preflight reads the host's recent comments, the ones it
# already holds, pairs the running account's latest request with the reviewer's
# next reply on the same PR, and warns when that reply is the refusal;
# `request-review` then posts nothing and exits 3 (`not reviewed: unserved`).
# An account the reviewer served, or one with no answered request, is unchanged.
#
# Driven end to end over the Host fake from fixture comment lists.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
printf 'me\n'   > "$SHIP_FAKE/host_identity.1.json"
printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"
cat > "$repo/docs/agents/ship.md" <<'EOF'
## Reviewers

### primary

Login: primary[bot]
Trigger: on-request
Request: None.
Workflow: None.
Cap: 1
Resolve: resolve-thread
Gating: no
Fallback-for: None.

### codex

Login: chatgpt-codex-connector[bot]
Trigger: on-request
Request: comment @codex review
Workflow: native codex
Cap: 1
Resolve: resolve-thread
Gating: no
Fallback-for: primary
Unserved-reply: create a Codex account

## Coding standards
EOF

refusal='To use Codex here, [create a Codex account and connect to github](https://x).'
req='@codex review  🤖 Posted by a ship run.'
c() { jq -cn --arg a "$1" --arg b "$2" --arg t "$3" --argjson i "$4" '{author: $a, body: $b, created_at: $t, issue: $i}'; }
comments() { printf '%s\n' "$@" | jq -s .; }   # newest first, as the host answers
# The run's clock is pinned (SHIP_NOW, 2026-12-08T00:00:00Z); a fixture time is
# that many seconds before it, inside the refusal's 24h window unless stated.
export SHIP_NOW=1796688000
ts() { date -u -d "@$((SHIP_NOW - $1))" +%Y-%m-%dT%H:%M:%SZ; }
T0=$(ts 10800) T1=$(ts 10795) TB=$(ts 13200) N0=$(ts 3600) N1=$(ts 3580) N2=$(ts 3570)

ship_unserved() { # <comments-json> [<reviewer login> [<account>]]: the library function over the block
  ( source "$scripts/_lib.sh"
    row=$(ship_reviewers "$(cat "$repo/docs/agents/ship.md")" | jq -c --arg l "${2:-$bot}" '.[] | select(.name == "codex") | .login = $l')
    ship_reviewer_unserved "$1" "$row" "${3:-me}" )
}
warn() { ( cd "$repo" && bash "$scripts/preflight.sh" none 2>/dev/null ) | jq -r '[.warnings[] | select(test("codex"))] | join("; ")'; }
ask()  { ( cd "$repo" && bash "$scripts/request-review.sh" 7 --reviewer codex 2>/dev/null ); }

# Case 1: my latest request on PR 5 drew the refusal.
bot='chatgpt-codex-connector[bot]'
comments "$(c "$bot" "$refusal" "$T1" 5)" "$(c me "$req" "$T0" 5)" \
  > "$SHIP_FAKE/host_repo_recent_comments.1.json"
check "preflight warns, naming the reviewer and the account" \
  'codex: unserved for me, the reply to its latest request was the refusal "create a Codex account"; the round is skipped' "$(warn)"
: > "$SHIP_FAKE/calls"
out=$(ask); rc=$?
check_rc "request-review exits 3 on the unserved account" 3 "$rc"
check "not reviewed: unserved, nothing requested" 'false unserved' "$(jq -r '"\(.requested) \(.not_reviewed)"' <<<"$out")"
check "no comment was posted" '' "$(grep -c '^host_pr_comment	' "$SHIP_FAKE/calls" | sed 's/^0$//')"

# Case 2: the same account, later served (a real review answered its newest request).
comments "$(c "$bot" 'Codex Review: Didn'"'"'t find any major issues.' "$N2" 9)" "$(c me "$req" "$N1" 9)" \
  "$(c "$bot" "$refusal" "$T1" 5)" "$(c me "$req" "$T0" 5)" \
  > "$SHIP_FAKE/host_repo_recent_comments.1.json"
check "a later served request clears the warning" '' "$(warn)"
: > "$SHIP_FAKE/calls"
out=$(ask); rc=$?
check_rc "request-review requests as before" 0 "$rc"
check "the request posted" 'true' "$(jq -r .requested <<<"$out")"

# Case 3: someone else was refused; I never asked.
comments "$(c "$bot" "$refusal" "$T1" 5)" "$(c teammate "$req" "$T0" 5)" \
  > "$SHIP_FAKE/host_repo_recent_comments.1.json"
check "another account's refusal is no evidence about mine" '' "$(warn)"

# Case 4: no comments, or the read fails: unchanged.
echo '[]' > "$SHIP_FAKE/host_repo_recent_comments.1.json"
check "no answered request, no warning" '' "$(warn)"
touch "$SHIP_FAKE/host_repo_recent_comments.1.fail"
check "an unreadable host answers as no evidence" '' "$(warn)"
rm -f "$SHIP_FAKE/host_repo_recent_comments.1.fail"


# Near misses, each read as no refusal for me: the bot's reply sits on another PR
# or before my request; or the refusal is not the reply's text.
check "a refusal on another PR is not the reply to my request" '' "$(ship_unserved "$(comments "$(c "$bot" "$refusal" "$T1" 6)" "$(c me "$req" "$T0" 5)")")"
check "a refusal posted before my request is not its reply" '' "$(ship_unserved "$(comments "$(c me "$req" "$T0" 5)" "$(c "$bot" "$refusal" "$TB" 5)")")"
check "a reply that is not the refusal clears me" '' "$(ship_unserved "$(comments "$(c "$bot" 'Codex Review: Didn'"'"'t find any major issues.' "$T1" 5)" "$(c me "$req" "$T0" 5)")")"
check "my newer request still unanswered leaves the older refusal deciding" 'create a Codex account' \
  "$(ship_unserved "$(comments "$(c me "$req" "$N0" 9)" "$(c "$bot" "$refusal" "$T1" 5)" "$(c me "$req" "$T0" 5)")")"
check "the text matches in any case" 'create a Codex account' \
  "$(ship_unserved "$(comments "$(c "$bot" 'TO USE CODEX HERE, CREATE A CODEX ACCOUNT' "$T1" 5)" "$(c me "$req" "$T0" 5)")")"
check "a Login: without [bot] still matches" 'create a Codex account' \
  "$(ship_unserved "$(comments "$(c "$bot" "$refusal" "$T1" 5)" "$(c me "$req" "$T0" 5)")" chatgpt-codex-connector)"
check "the account matches in any case" 'create a Codex account' \
  "$(ship_unserved "$(comments "$(c "$bot" "$refusal" "$T1" 5)" "$(c Me "$req" "$T0" 5)")" "$bot" ME)"
old=$(ts 200000) oldr=$(ts 199995)
check "a refusal older than 24h is stale, so the account is asked again" '' \
  "$(ship_unserved "$(comments "$(c "$bot" "$refusal" "$oldr" 5)" "$(c me "$req" "$old" 5)")")"
comments "$(c "$bot" "$refusal" "$oldr" 5)" "$(c me "$req" "$old" 5)" > "$SHIP_FAKE/host_repo_recent_comments.1.json"
check "a stale refusal draws no warning" '' "$(warn)"
out=$(ask); rc=$?
check_rc "request-review posts again past the window" 0 "$rc"
check "the re-request posted" 'true' "$(jq -r .requested <<<"$out")"
check "a refusal 86399s old is inside the window" 'create a Codex account' \
  "$(ship_unserved "$(comments "$(c "$bot" "$refusal" "$(ts 86399)" 5)" "$(c me "$req" "$(ts 90000)" 5)")")"
check "a refusal exactly 86400s old is at the edge, so stale" '' \
  "$(ship_unserved "$(comments "$(c "$bot" "$refusal" "$(ts 86400)" 5)" "$(c me "$req" "$(ts 90000)" 5)")")"
check "SHIP_UNSERVED_WINDOW moves the edge" '' \
  "$(SHIP_UNSERVED_WINDOW=60 ship_unserved "$(comments "$(c "$bot" "$refusal" "$T1" 5)" "$(c me "$req" "$T0" 5)")")"
check "malformed comments are no evidence" '' "$(ship_unserved 'not json')"

# request-review over a failed read requests as usual.
touch "$SHIP_FAKE/host_repo_recent_comments.1.fail"
out=$(ask); rc=$?
check_rc "a failed comments read still requests" 0 "$rc"
rm -f "$SHIP_FAKE/host_repo_recent_comments.1.fail"

finish
