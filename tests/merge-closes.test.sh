#!/usr/bin/env bash
# `merge <pr> <parent> <head> --closes <sub-issue>`, a split run's merge
# (#1734): it closes the sub-issue, never the parent, frees both, and reads the
# parent back open. A PR body naming the wrong issue is refused before the
# merge call, a forgotten --closes included. Driven over the Host fake with
# host_issue_get answering per issue, since a merge reads two.
# Turn check: names merge.sh, body.sh and core.sh, whose fixture lives in tests/merge-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/merge-lib.sh

root=$PWD
# Issue state is kept per issue in $SHIP_FAKE/issue-<n>.json, and the writes
# change it, so a flag is true only when the write reached that issue.
cat > "$work/adapter.sh" <<FAKE
source "$root/tests/host-fake.sh" || return 1
_log() { local IFS=\$'\t'; printf '%s\n' "\$*" >> "\$SHIP_FAKE/calls"; }
_put() { [ ! -e "\$SHIP_FAKE/stuck-\$1" ] || return 1
  jq "\${@:2}" "\$SHIP_FAKE/issue-\$1.json" > "\$SHIP_FAKE/tmp" && mv "\$SHIP_FAKE/tmp" "\$SHIP_FAKE/issue-\$1.json"; }
host_issue_get() { _log host_issue_get "\$@"; cat "\$SHIP_FAKE/issue-\$1.json" 2>/dev/null; }
host_issue_close() { _log host_issue_close "\$@"; _put "\$1" '.state = "closed"'; }
host_issue_unassign() { _log host_issue_unassign "\$@"; _put "\$1" --arg m "\$2" '.assignees -= [\$m]'; }
host_issue_remove_label() { _log host_issue_remove_label "\$@"; _put "\$1" --arg l "\$2" '.labels -= [\$l]'; }
FAKE
export SHIP_HOST_ADAPTER=$work/adapter.sh
admit 74 "$A"
issue() { jq -n --argjson n "$1" --arg s "$2" '{number: $n, state: $s, assignees: ["me"], labels: ["ready-for-agent"]}' > "$SHIP_FAKE/issue-$1.json"; }
body_of() { jq --arg b "$1" '.body = $b' "$SHIP_FAKE/host_pr_get.1.json" > "$work/pr"; mv "$work/pr" "$SHIP_FAKE/host_pr_get.1.json"; }
# start <body> [<sub state after the merge>] [<parent state>]: an open PR that merges.
start() {
  reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
  body_of "$1"
  printf 'me\n' > "$SHIP_FAKE/host_identity.1.json"
  issue 866 "${2:-closed}"; issue 74 "${3:-open}"
}
m()      { ( cd "$repo" && bash "$mech" "$@" 2>/dev/null ); }
title_of() { jq --arg t "$1" '.title = $t' "$SHIP_FAKE/host_pr_get.1.json" > "$work/pr"; mv "$work/pr" "$SHIP_FAKE/host_pr_get.1.json"; }
called() { grep -c "^$1${T}$2" "$SHIP_FAKE/calls"; }
split=$'Closes #866\nPart of #74\n\n## Summary'

start "$split"
out=$(m 7 74 "$A" --closes 866); rc=$?
check_rc "a split run's merge, admitted in the parent's Run file, exits 0" 0 "$rc"
check "every step reads true" true "$(jq 'all(.[]; . == true)' <<<"$out")"
check "it reports the parent open" true "$(jq .parent_open <<<"$out")"
check "it closes neither issue itself when the link fired" "0 0" "$(called host_issue_close 866) $(called host_issue_close 74)"
check "both issues are unassigned" "1 1" "$(called host_issue_unassign 866) $(called host_issue_unassign 74)"
check "ready-for-agent comes off both" "1 1" "$(called host_issue_remove_label 866) $(called host_issue_remove_label 74)"

start "$split" open
out=$(m 7 74 "$A" --closes 866); rc=$?
check_rc "a link that did not fire still ends green" 0 "$rc"
check "the sub-issue is closed and the parent sent no close" "1 0" "$(called host_issue_close 866) $(called host_issue_close 74)"

start "$split" closed closed
out=$(m 7 74 "$A" --closes 866); rc=$?
check_rc "a parent that reads closed after the merge exits 1" 1 "$rc"
check "it is reported not open, the merge standing" "true false" "$(jq -r '"\(.merged) \(.parent_open)"' <<<"$out")"

start "$split"; rm "$SHIP_FAKE/issue-74.json"
out=$(m 7 74 "$A" --closes 866); rc=$?
check_rc "a parent that cannot be read exits 1" 1 "$rc"
check "and is not reported open" false "$(jq -r .parent_open <<<"$out")"

for who in 74 866; do
  start "$split"; : > "$SHIP_FAKE/stuck-$who"
  out=$(m 7 74 "$A" --closes 866); rc=$?
  check_rc "a claim and label stuck on #$who alone exit 1" 1 "$rc"
  check "with #$who stuck neither flag reads true" "false false" "$(jq -r '"\(.claim_released) \(.ready_for_agent_removed)"' <<<"$out")"
done

# An already-merged PR finishes the steps, whatever its body says by then.
start $'Closes #866\n\nwould have closed #74'; pr 1 merged "$A"
out=$(m 7 74 "$A" --closes 866); rc=$?
check_rc "a re-run on the merged PR finishes the steps" 0 "$rc"
check "and sends no merge call" 0 "$(grep -c '^host_pr_merge' "$SHIP_FAKE/calls")"

# --- the refusals ------------------------------------------------------------
start $'Closes #866\n\n## Summary\n\nwould have closed #74'
out=$(m 7 74 "$A" --closes 866); rc=$?
check_rc "--closes refuses a body that closes the parent" 1 "$rc"
check "naming it" "closes-parent: the body of PR 7 closes #74, which stays open under --closes 866" "$(jq -r .error <<<"$out")"
check "its remedy rewords the body" yes "$(r=$(jq -r .remedy <<<"$out"); [[ $r == *update-pr-body*'merge gate'* ]] && echo yes || echo "$r")"
no_merge "a body closing the parent"

for bad in 'Closes: #74' 'Closes owner/repo#74' 'Closes: https://github.com/owner/repo/issues/74' 'Closes GH-74'; do
  start $'Closes #866\n\n## Summary\n\n'"$bad"
  out=$(m 7 74 "$A" --closes 866); rc=$?
  check_rc "a body holding '$bad' is refused" 1 "$rc"
  check "'$bad': as closes-parent" "closes-parent: the body of PR 7 closes #74, which stays open under --closes 866" "$(jq -r .error <<<"$out")"
  no_merge "a body holding '$bad'"
  start "$split"; title_of "fix: $bad"
  out=$(m 7 74 "$A" --closes 866); rc=$?
  check_rc "a title holding '$bad' is refused" 1 "$rc"
  check "'$bad' in the title: as closes-parent, naming the title" "closes-parent: the title of PR 7 closes #74, which stays open under --closes 866" "$(jq -r .error <<<"$out")"
  check "'$bad' in the title: the remedy names update-pr-title" yes "$(r=$(jq -r .remedy <<<"$out"); [[ $r == *update-pr-title*'merge gate'* ]] && echo yes || echo "$r")"
  no_merge "a title holding '$bad'"
done
start "$split"; title_of 'fix: closes #74'
pr 1 merged "$A"; body_of "$split"; title_of 'fix: closes #74'
m 7 74 "$A" --closes 866 >/dev/null; rc=$?
check_rc "a merged PR's title is not refused" 0 "$rc"
start 'Closes #74' closed closed; title_of 'fix: closes #12'
m 7 74 "$A" >/dev/null; rc=$?
check_rc "without --closes no title is refused" 0 "$rc"

for st in open merged; do
  start 'Closes: #12' closed closed; pr 1 "$st" "$A"; body_of 'Closes: #12'
  out=$(m 7 74 "$A"); rc=$?
  check_rc "a body closing only another issue, in the colon form, is refused on the $st PR" 1 "$rc"
  check "$st: as closes-other" "closes-other: the body of PR 7 closes another issue, not #74: Closes: #12" "$(jq -r .error <<<"$out")"
  no_merge "Closes: #12 on the $st PR"
done
start $'Closes: #74\n\nFixes #12' closed closed
m 7 74 "$A" >/dev/null; rc=$?
check_rc "the colon form beside another issue's line merges" 0 "$rc"

start "$split"
out=$(m 7 74 "$A"); rc=$?
check_rc "a forgotten --closes is refused" 1 "$rc"
check "naming the issue the body closes" "closes-other: the body of PR 7 closes another issue, not #74: Closes #866" "$(jq -r .error <<<"$out")"
check "its remedy names --closes" yes "$(r=$(jq -r .remedy <<<"$out"); [[ $r == *'--closes <sub-issue>'* ]] && echo yes || echo "$r")"
no_merge "a forgotten --closes"

start "$split"
out=$(m 7 74 "$A" --closes 867); rc=$?
check_rc "a mistyped --closes is refused" 1 "$rc"
check "naming the number typed and the line the body has" "closes-other: the body of PR 7 closes another issue, not #867: Closes #866" "$(jq -r .error <<<"$out")"
no_merge "a mistyped --closes"

start $'Part of #74\n\n## Summary'
m 7 74 "$A" --closes 866 >/dev/null; rc=$?
check_rc "--closes with a body closing no issue merges, as on Azure DevOps" 0 "$rc"

start "$split"; pr 1 merged "$A"
body_of "$split"
out=$(m 7 74 "$A"); rc=$?
check_rc "a re-run that forgets --closes on the merged PR is refused too" 1 "$rc"
check "as closes-other, sent back to merge and not to the gate" "true true" \
  "$(jq -r '"\(.error | startswith("closes-other: ")) \(.remedy | endswith("then merge again"))"' <<<"$out")"
check "and closes nothing" 0 "$(grep -c '^host_issue_close' "$SHIP_FAKE/calls")"

for b in '' $'Part of #74\n\n`Closes #866`' $'Closes #74\n\nAlso fixes #12'; do
  start "$b" closed closed
  out=$(m 7 74 "$A"); rc=$?
  check_rc "without --closes a body reading '${b//$'\n'/ }' merges as before" 0 "$rc"
  check "'${b//$'\n'/ }': the answer has no parent_open" false "$(jq 'has("parent_open")' <<<"$out")"
done

# --- usage errors, before any host call --------------------------------------
takes="--closes takes the number of the sub-issue"
usage_case() { # <label> <error prefix> <args...>
  local label=$1 want=$2 rc out; shift 2
  reset; out=$(m "$@"); rc=$?
  check_rc "$label is a usage error" 2 "$rc"
  check "$label answers the expected error" yes "$(e=$(jq -r .error <<<"$out"); [[ $e == "$want"* ]] && echo yes || echo "$e")"
  check "$label makes no host call" none "$([ -s "$SHIP_FAKE/calls" ] && echo called || echo none)"
}
usage_case "--closes on a none run" "$takes" 7 none "$A" --run t --closes 866
usage_case "--closes with the run's own issue" "$takes" 7 74 "$A" --closes 74
usage_case "--closes with a word" "$takes" 7 74 "$A" --closes sub
usage_case "--closes with no value" "usage: " 7 74 "$A" --closes

finish
