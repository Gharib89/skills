#!/usr/bin/env bash
# poll-pr --reviewer on a native Codex block (`Workflow: native codex`): a
# comment transport with no workflow run behind it, whose round status is read
# off the PR itself. The payloads under tests/fixtures/codex/ are the bodies
# Codex posted on the #500 probe PRs (#504 findings, #505 clean), its
# marker-led clean comment on #736 (clean-marked.md) and the reply it posted on
# issue #500. The synthesized bodies are the status rows below (in progress, a
# state the probe saw only as "Completed", stale, unparseable, or carrying a
# second marker) and the marker-led notices of the #736 cases. Trailing
# whitespace is stripped from the saved bodies, for the house style; nothing
# reads it.
#
# Driven end to end over the Host fake and a throwaway repo whose origin names
# GitHub, as reviewer-run.test.sh drives the workflow transport.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/poll-pr.sh
fx=$PWD/tests/fixtures/codex
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
cat > "$repo/docs/agents/ship.md" <<'EOF'
## Reviewers

### codex

Login: chatgpt-codex-connector[bot]
Trigger: on-request
Request: comment @codex review
Workflow: native codex
Cap: 3
Gating: no

## Coding standards
EOF

bot='chatgpt-codex-connector[bot]'
since=2026-10-07T12:28:13Z
head=9ffa460496e3250311111218d4350b0f666d1372
empty='{"on_head":[],"all":[],"total":0}'
findings=$(jq -cn --arg b "$(cat "$fx/findings-review.md")" --arg l "$bot" \
  '{id: "5442290679", login: $l, state: "comment", submitted_at: "2026-10-07T12:31:04Z", body: $b}
   | {on_head: [.], all: [.], total: 1}')

reset() { # [<head>]
  rm -f "$SHIP_FAKE"/*
  jq -cn --arg h "${1:-$head}" '{number: 7, url: "https://example.invalid/7", title: "t", body: "",
    head_sha: $h, head_ref: "feat/x-7", base_ref: "main", state: "open", mergeable: "clean"}' \
    > "$SHIP_FAKE/host_pr_get.1.json"
  echo null > "$SHIP_FAKE/host_pr_reviewer_blocked.1.json"
  echo '[]' > "$SHIP_FAKE/host_pr_threads.1.json"
  printf '%s\n' "$empty" > "$SHIP_FAKE/host_pr_reviews.1.json"
}
# activity <n> [comment|reaction]...: the n-th native-activity answer. A comment
# is `c|<file>|<created_at>[|<updated_at>]` by the bot, the file read from the
# scratch dir before the fixtures; `eyes` is the bot's 👀 on the request
# comment; `thumbs|<at>` its 👍 on the PR.
activity() {
  local n=$1 cs='[]' pr='[]' rq='[]' a f c u; shift
  for a in "$@"; do
    case $a in
      eyes) rq='[{"content":"eyes","login":"chatgpt-codex-connector[bot]","created_at":"2026-10-07T12:28:24Z"}]' ;;
      thumbs\|*) pr=$(jq -cn --arg t "${a#thumbs|}" --arg l "$bot" '[{content: "+1", login: $l, created_at: $t}]') ;;
      c\|*) IFS='|' read -r _ f c u <<<"$a"
           cs=$(jq -c --arg b "$(cat "$work/$f" 2>/dev/null || cat "$fx/$f")" --arg c "$c" --arg u "${u:-$c}" --arg l "$bot" \
             '. + [{id: (length + 100), login: $l, created_at: $c, updated_at: $u, body: $b, url: "https://example.invalid/c"}]' <<<"$cs") ;;
    esac
  done
  jq -cn --argjson c "$cs" --argjson p "$pr" --argjson r "$rq" \
    '{comments: ([{id: 1, login: "me", created_at: "2026-10-07T12:28:13Z", updated_at: "2026-10-07T12:28:13Z",
                   body: "@codex review", url: "https://example.invalid/r"}] + $c),
      pr_reactions: $p, request_reactions: $r}' > "$SHIP_FAKE/host_pr_native_activity.$n.json"
}
poll() { ( cd "$repo" && bash "${rebased:-$mech}" 7 --reviewer codex --since "$since" --timeout 0 --interval 1 "$@" ); }
calls() { cat "$SHIP_FAKE/host_$1.n" 2>/dev/null || echo 0; }
# An in-progress row: the probe's Completed row with its status cell replaced.
sed 's/✅ \*\*Completed\*\*/⏳ **In progress**/' "$fx/summary-completed.md" > "$work/summary-progress.md"
# The same Completed row naming a commit that is not the head.
sed 's/`9ffa460`/`1111111`/' "$fx/summary-completed.md" > "$work/summary-stale.md"
sed 's/`9ffa460`/9ffa460/' "$fx/summary-completed.md" > "$work/summary-nosha.md"

# The findings round, as #504 delivered it: 👀 and an in-progress row first,
# then the formal review on the head. The 👀 holds the window past --timeout 0.
# The fixtures date the request 2026-10-07, past the ceiling, so the cases that
# hold run a ceiling_copy; the rest is the real mechanic.
ceiling_copy "$work/rebased" "$since" 1800
reset
activity 1 eyes "c|summary-progress.md|2026-10-07T12:28:29Z"
activity 2 "c|summary-completed.md|2026-10-07T12:28:29Z|2026-10-07T12:31:08Z"
printf '%s\n' "$findings" > "$SHIP_FAKE/host_pr_reviews.2.json"
out=$(rebased=$work/rebased/poll-pr.sh poll --brief); rc=$?
check "a findings round lands after the in-progress pass" '0 since null' \
  "$rc $(jq -r '.landed_by, .not_reviewed' <<<"$out" | xargs)"
check "the in-progress pass held the window for a second read" 2 "$(calls pr_reviews)"
check "the round is the formal review" 5442290679 "$(jq -r '.rounds[0].id' <<<"$out")"
check "the status is reported on reviewer_run" '"completed success"' \
  "$(jq -c '.reviewer_run | "\(.status) \(.conclusion)"' <<<"$out")"

# An in-progress row with no 👀 holds the window the same way.
reset
activity 1 "c|summary-progress.md|2026-10-07T12:28:29Z"
activity 2 "c|summary-completed.md|2026-10-07T12:28:29Z|2026-10-07T12:31:08Z"
printf '%s\n' "$findings" > "$SHIP_FAKE/host_pr_reviews.2.json"
out=$(rebased=$work/rebased/poll-pr.sh poll); rc=$?
check "an in-progress status row holds the window until the round" '0 since' \
  "$rc $(jq -r .landed_by <<<"$out")"

# The ceiling counts from the request, not the call (#952): a fresh call, no
# cursor, on a request already past the ceiling whose status still reads in
# progress grades the round still-running at once instead of opening a new
# window and answering pending at the call cap.
reset
activity 1 "c|summary-progress.md|2026-10-07T12:28:29Z"
out=$(SHIP_CALL_CAP=3 poll); rc=$?
check "a stuck status on a request past the ceiling is still-running" '1 still-running null null' \
  "$rc $(jq -r '.not_reviewed, .status, .cursor' <<<"$out" | xargs)"
# The ceiling's last tick, on a clock the case controls: a `date` stub whose
# every `+%s` reads one second past the last, from the instant clock() sets.
# The poll's ninth read (the call's start, the pass's start, the bound of each of
# the six host reads of the pass, then `now`) is the one the ceiling is checked
# on, so clock 1790 decides at 1799 s, inside the
# ceiling, and holds the window to the call cap, and clock 1791 decides at
# exactly 1800 s and grades the run at once. A shift in the read count breaks
# the pair rather than passing it. The cap is nine ticks: the pass's reads fit
# inside it, since a read that starts on a spent cap pends, and the nap's tick
# after the decision spends it.
mkdir -p "$work/bin"
cat > "$work/bin/date" <<'STUB'
#!/usr/bin/env bash
[ "$*" = +%s ] || exec /usr/bin/env -i PATH=/usr/bin:/bin date "$@"
t=$(($(cat "$CLOCK") + 1)); echo "$t" > "$CLOCK"; echo "$t"
STUB
chmod +x "$work/bin/date"
clock() { echo $(($(jq -rn --arg s "$since" '$s | fromdateiso8601') + $1)) > "$work/clock"; }
staged() { PATH="$work/bin:$PATH" CLOCK=$work/clock SHIP_CALL_CAP=9 poll; }
reset
activity 1 "c|summary-progress.md|2026-10-07T12:28:29Z"
clock 1790
out=$(staged); rc=$?
check "a stuck status a second inside the ceiling still answers pending" '1 pending null' \
  "$rc $(jq -r '.status, .not_reviewed' <<<"$out" | xargs)"
check "and carries a cursor to resume it" true "$(jq '.cursor | type == "string"' <<<"$out")"
reset
activity 1 "c|summary-progress.md|2026-10-07T12:28:29Z"
clock 1791
out=$(staged); rc=$?
check "a stuck status on the ceiling's exact tick is still-running" '1 still-running null null' \
  "$rc $(jq -r '.not_reviewed, .status, .cursor' <<<"$out" | xargs)"

# The clean round, as #505 delivered it: no formal review, an issue comment
# naming the reviewed commit, then 👍 on the PR. It is a landed round.
clean_head=7e1ab20b3c610e03bb4d968237f5a567815917d6
since=2026-10-07T12:36:17Z
reset "$clean_head"
sed 's/`9ffa460`/`7e1ab20`/' "$fx/summary-completed.md" > "$work/summary-clean.md"
activity 1 "c|summary-clean.md|2026-10-07T12:36:32Z|2026-10-07T12:38:05Z" \
  "c|clean.md|2026-10-07T12:38:02Z" "thumbs|2026-10-07T12:38:07Z"
out=$(poll --brief); rc=$?
check "a clean comment with no review is a landed round" '0 since null' \
  "$rc $(jq -r '.landed_by, .not_reviewed' <<<"$out" | xargs)"
check "the clean round reads as Codex's own words" "Codex Review: Didn't find any major issues. Hooray!" \
  "$(jq -r '.rounds[0].body' <<<"$out" | head -1)"
# A clean round names the commit it read, so a stop can be stamped at it (#1487):
# the comment's own `Reviewed commit:` line.
check "a clean comment's round carries the commit it says it reviewed" 7e1ab20b3c \
  "$(jq -r '.rounds[0].commit_id' <<<"$out")"

# The clean comment as #736 got it (clean-marked.md): an HTML comment marker
# line opens it. The comment alone lands the round, before any 👍.
reset "$clean_head"
activity 1 "c|summary-clean.md|2026-10-07T12:36:32Z|2026-10-07T12:38:05Z" "c|clean-marked.md|2026-10-07T12:38:02Z"
out=$(poll --brief); rc=$?
check "a clean comment opening with a marker line is a landed round" '0 since null' \
  "$rc $(jq -r '.landed_by, .not_reviewed' <<<"$out" | xargs)"
check "its own Reviewed commit line outranks the status row's" fea8b9e3a7 \
  "$(jq -r '.rounds[0].commit_id' <<<"$out")"
# A clean comment with no such line takes the commit of the Completed status row.
printf 'Codex Review: Didn'"'"'t find any major issues.\n' > "$work/clean-bare.md"
reset "$clean_head"
activity 1 "c|summary-clean.md|2026-10-07T12:36:32Z|2026-10-07T12:38:05Z" "c|clean-bare.md|2026-10-07T12:38:02Z"
out=$(poll --brief); rc=$?
check "a clean comment naming no commit takes the Completed row's" '0 7e1ab20' \
  "$rc $(jq -r '.rounds[0].commit_id' <<<"$out")"
# The status comment carries markers too (a second one added here). Alone, it
# stays status, read for its row: neither a round nor a notice.
{ echo '<!-- codex-review-state:v1 {"status":"completed"} -->'; cat "$work/summary-clean.md"; } > "$work/summary-marked.md"
reset "$clean_head"
activity 1 "c|summary-marked.md|2026-10-07T12:36:32Z|2026-10-07T12:38:05Z"
out=$(poll --brief); rc=$?
check "a status comment with two markers is neither a round nor a notice" '1 0 null' \
  "$rc $(jq -r '(.rounds | length), .reviewer_blocked' <<<"$out" | xargs)"
# Clean words below another first prose line make no clean round, whatever the
# marker's name.
printf '<!-- codex-future:v2 -->\n\nSomething went wrong.\n\nCodex Review: Didn'"'"'t find any major issues.\n' > "$work/clean-late.md"
reset "$clean_head"
activity 1 "c|clean-late.md|2026-10-07T12:38:02Z"
out=$(poll); rc=$?
check "the clean words past the first prose line are no round" '1 null blocked' \
  "$rc $(jq -r '.landed_by, .not_reviewed' <<<"$out" | xargs)"
check "a marked notice reports its first prose line, not the marker" 'Something went wrong.' \
  "$(jq -r .reviewer_blocked <<<"$out")"
# Prose between two comments on one line is prose, not a marker line.
printf '<!-- a --> Quota hit <!-- b -->\nCodex Review: Didn'"'"'t find any major issues.\n' > "$work/inline-marker.md"
reset "$clean_head"
activity 1 "c|inline-marker.md|2026-10-07T12:38:02Z"
out=$(poll); rc=$?
check "a line with prose between two comments is the first prose line" '1 blocked <!-- a --> Quota hit <!-- b -->' \
  "$rc $(jq -r '"\(.not_reviewed) \(.reviewer_blocked)"' <<<"$out")"

# 👍 on the PR alone is Codex's other clean signal.
reset "$clean_head"
activity 1 "c|summary-clean.md|2026-10-07T12:36:32Z|2026-10-07T12:38:05Z" "thumbs|2026-10-07T12:38:07Z"
out=$(poll); rc=$?
check "a 👍 on the PR with no comment is a landed round" '0 since null' \
  "$rc $(jq -r '.landed_by, .not_reviewed' <<<"$out" | xargs)"
check "the 👍 round carries the Completed row's commit" 7e1ab20 \
  "$(jq -r '.reviews.all[0].commit_id' <<<"$out")"
# A 👍 with no status row this request touched names no commit: null, which
# stops the loop on `no reviewed commit` rather than guessing the head.
reset "$clean_head"
activity 1 "thumbs|2026-10-07T12:38:07Z"
out=$(poll); rc=$?
check "a 👍 with no status row lands with a null commit" '0 since null' \
  "$rc $(jq -c '.landed_by, .reviews.all[0].commit_id' <<<"$out" | xargs)"
# An in-progress row names the commit a round is reading now, not the one the
# 👍 answered.
reset "$clean_head"
activity 1 "c|summary-progress.md|2026-10-07T12:36:32Z|2026-10-07T12:38:05Z" "thumbs|2026-10-07T12:38:07Z"
out=$(poll); rc=$?
check "a 👍 beside an in-progress row lands with a null commit" '0 since null' \
  "$rc $(jq -c '.landed_by, .reviews.all[0].commit_id' <<<"$out" | xargs)"
# A 👍 from before the request is an older round's.
reset "$clean_head"
activity 1 "thumbs|2026-10-07T12:00:00Z"
out=$(poll); rc=$?
check "a 👍 older than the request lands nothing" '1 null never-queued' \
  "$rc $(jq -r '.landed_by, .not_reviewed' <<<"$out" | xargs)"

# Silence: no 👀, no status row, no comment. An unconnected repo is this.
since=2026-10-07T12:28:13Z
reset
activity 1
out=$(poll); rc=$?
check "silence past the window is never-queued" '1 never-queued none' \
  "$rc $(jq -r '.not_reviewed, .reviewer_run.status' <<<"$out" | xargs)"
# A Completed row from an older request (untouched since this one) is not this
# request's status.
reset
activity 1 "c|summary-completed.md|2026-10-07T12:00:00Z|2026-10-07T12:05:00Z"
out=$(poll); rc=$?
check "an older request's status row is no status for this one" '1 never-queued' \
  "$rc $(jq -r .not_reviewed <<<"$out")"

# A bot reply that is neither a review nor the clean marker: the reply Codex
# posted on issue #500 for want of an environment. Its text is the reason.
reset
activity 1 "c|env-reply.md|2026-10-07T12:28:20Z"
out=$(poll); rc=$?
check "an unrecognised bot reply is blocked" '1 blocked since' \
  "$rc $(jq -r '.not_reviewed, .refused_by' <<<"$out" | xargs)"
check "the reply's text is kept as the notice" \
  "To use Codex here, [create an environment for this repo](https://chatgpt.com/codex/cloud/settings/environments)." \
  "$(jq -r .reviewer_blocked <<<"$out")"

# A Completed row on a commit that is not the head, with nothing delivered.
reset
activity 1 "c|summary-stale.md|2026-10-07T12:28:29Z|2026-10-07T12:31:08Z"
out=$(poll); rc=$?
check "a Completed row on a stale head is not reviewed" '1 stale-head' \
  "$rc $(jq -r .not_reviewed <<<"$out")"

# A Completed row whose commit cell this reader cannot parse names no commit:
# a failed read, not a stale head.
reset
activity 1 "c|summary-nosha.md|2026-10-07T12:28:29Z|2026-10-07T12:31:08Z"
out=$(poll); rc=$?
check "a Completed row with no readable commit is unreachable" '1 unreachable unavailable' \
  "$rc $(jq -r '.not_reviewed, .reviewer_run' <<<"$out" | xargs)"

# The read failing is no evidence about the reviewer.
reset
touch "$SHIP_FAKE/host_pr_native_activity.1.fail"
out=$(poll); rc=$?
check "an unreadable native status is unreachable" '1 unreachable unavailable' \
  "$rc $(jq -r '.not_reviewed, .reviewer_run' <<<"$out" | xargs)"
check "the native read names the request it follows" "host_pr_native_activity	7	$since	@codex review" \
  "$(grep '^host_pr_native_activity' "$SHIP_FAKE/calls" | head -1)"

# Decoys: the clean words in a human's comment are no round, and rows the host
# leaves without a login or a body (a deleted account, an empty reply) are read
# rather than failing the read.
reset
jq -cn --arg b "$(cat "$fx/clean.md")" '{comments: [
    {id: 1, login: "me", created_at: "2026-10-07T12:28:13Z", updated_at: "2026-10-07T12:28:13Z", body: "@codex review", url: "u"},
    {id: 2, login: "me", created_at: "2026-10-07T12:30:00Z", updated_at: "2026-10-07T12:30:00Z", body: $b, url: "u"},
    {id: 3, login: null, created_at: "2026-10-07T12:30:01Z", updated_at: "2026-10-07T12:30:01Z", body: null, url: "u"}],
  pr_reactions: [], request_reactions: []}' > "$SHIP_FAKE/host_pr_native_activity.1.json"
out=$(poll); rc=$?
check "a human comment carrying the clean words lands nothing" '1 null never-queued' \
  "$rc $(jq -r '.landed_by, .not_reviewed' <<<"$out" | xargs)"
reset
jq -cn '{comments: [{id: 4, login: "chatgpt-codex-connector[bot]", created_at: "2026-10-07T12:29:00Z",
    updated_at: "2026-10-07T12:29:00Z", body: null, url: "u"}], pr_reactions: [], request_reactions: []}' \
  > "$SHIP_FAKE/host_pr_native_activity.1.json"
out=$(poll); rc=$?
check "a bodiless bot reply is still a refusal, not an unreadable status" '1 blocked' \
  "$rc $(jq -r .not_reviewed <<<"$out")"

# An older quota notice by the same login does not hide this request's reply.
reset
echo '{"line":"an older quota notice","at":"2026-10-07T11:00:00Z"}' > "$SHIP_FAKE/host_pr_reviewer_blocked.1.json"
activity 1 "c|env-reply.md|2026-10-07T12:28:20Z"
out=$(poll); rc=$?
check "the native reply outranks an older notice" '1 blocked since' \
  "$rc $(jq -r '.not_reviewed, .refused_by' <<<"$out" | xargs)"

finish
