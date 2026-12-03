#!/usr/bin/env bash
# merge driven end to end over the Host fake (tests/host-fake.sh), against a
# local bare origin whose path names GitHub so host detection still runs (#635).
# The subject is what `merge` binds: it lands only the head the merge gate
# read, so a push after the gate refuses `head-moved` with no merge call, the
# head reaches the Host's merge call for the host to enforce, and the remote
# branch is deleted only while it still holds the PR's head, so a branch
# recreated under that name after the merge keeps its commits. It also refuses,
# with nothing merged, a head whose checks are not settled, a head with no
# admission record in the Run file, and a cloud sandbox whose profile says that
# lane does not merge (#1204).
# Turn check: names merge.sh, run-file.sh and _lib.sh, whose fixture lives in tests/merge-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/merge-lib.sh

out=$(cd "$repo" && bash "$mech" 7 none 2>&1); rc=$?
check_rc "merge without a head is a usage error" 2 "$rc"
check "and names the head in its usage line" true \
  "$(grep -qF 'usage: merge <pr> <issue|none> <head> [--worktree <path>, the feature checkout to run the main-checkout lookup and the base freshness check from, and whose claim nonce a release removes, default the current directory; teardown is cleanup, run after this] [--run <issue|slug>, the run whose Run file holds the admission record, default the issue, required for none]' <<<"$out" && echo true)"

reset; push_at "$A"; pr 1 open "$A"
out=$(run 7 none "$C" 2>/dev/null); rc=$?
check_rc "an open PR whose head moved past the gated head is refused" 1 "$rc"
check "the refusal names the current head and the gated head" "head-moved: $A != $C" "$(jq -r .error <<<"$out")"
check "and names its remedy: the gate re-reads the new head" true "$(jq -r .remedy <<<"$out" | grep -qF "ci-wait 7 --sha $A --save t" && echo true)"
check "and no merge call reaches the host" 0 "$(grep -c '^host_pr_merge' "$SHIP_FAKE/calls")"
check "and the branch stays on origin" "$A" "$(at)"

reset; push_at "$A"; pr 1 open "$A"
out=$(cd "$repo" && bash "$mech" 7 none "$C" 2>/dev/null); rc=$?
check_rc "merge none without --run is a usage error, even with the head moved" 2 "$rc"
check "and names the flag it needs" "merge none needs --run <slug>, the Run file holding the admission record" "$(jq -r .error <<<"$out")"

reset; push_at "$A"; pr 1 closed "$A"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check_rc "a closed PR is refused" 1 "$rc"
check "the refusal names its state" "pr-closed: closed" "$(jq -r .error <<<"$out")"
check "and names its remedy: the run reopens no PR" true "$(jq -r .remedy <<<"$out" | grep -qF 'the run reopens no PR' && echo true)"
check "and no merge call reaches the host" 0 "$(grep -c '^host_pr_merge' "$SHIP_FAKE/calls")"

for f in head_sha head_ref base_ref title; do
  reset; push_at "$A"; pr 1 merged "$A"; jq --arg f "$f" 'del(.[$f])' "$SHIP_FAKE/host_pr_get.1.json" > "$work/pr"
  mv "$work/pr" "$SHIP_FAKE/host_pr_get.1.json"
  out=$(run 7 none "$A" 2>/dev/null); rc=$?
  check_rc "a PR read with no $f is a tooling error, not a verdict" 2 "$rc"
  check "and the branch stays on origin with no $f" "$A" "$(at)"
done

reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check_rc "an open PR at the gated head merges" 0 "$rc"
check "the gated head reaches the host's merge call" "host_pr_merge${T}7${T}fix: x (#7)${T}$A" \
  "$(grep '^host_pr_merge' "$SHIP_FAKE/calls")"
check "the branch at the PR's head is deleted" "" "$(at)"
check "and reported deleted" true "$(jq -r .remote_branch_deleted <<<"$out")"
check "the verified merged head survives remote deletion as cleanup proof" "$A" "$(g rev-parse refs/ship/merged/fix/x)"

reset; push_at "$A"; pr 1 merged "$A"
realgit=$(command -v git); mkdir -p "$work/bin"
printf '#!/bin/sh\n[ "$3" = update-ref ] && [ "$4" = refs/ship/merged/fix/x ] && exit 1\nexec %s "$@"\n' "$realgit" > "$work/bin/git"
chmod +x "$work/bin/git"
out=$(PATH="$work/bin:$PATH" run 7 none "$A" 2>"$work/err"); rc=$?
check_rc "a failed merge-proof write stops teardown" 1 "$rc"
check "proof failure preserves the confirmed merge result" true "$(jq -r .merged <<<"$out")"
check "proof failure leaves the remote branch" "$A" "$(at)"
check "proof failure explains retention" yes "$(grep -q 'cannot retain merged head' "$work/err" && echo yes || echo no)"

reset; push_at "$C"; pr 1 merged "$A"
out=$(run 7 none "$A" 2>"$work/err"); rc=$?
check_rc "a re-run whose branch was recreated at another commit is not a false step" 0 "$rc"
check "the recreated branch keeps its commits" "$C" "$(at)"
check "and is reported as no longer the PR's branch" true "$(jq -r .remote_branch_deleted <<<"$out")"
check "with a note on stderr naming both commits" 1 "$(grep -c "$C.*$A\|$A.*$C" "$work/err")"

reset; g push -q origin --delete fix/x 2>/dev/null; pr 1 merged "$A"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check_rc "a re-run whose branch is already gone exits 0" 0 "$rc"
check "an absent branch reads as deleted" true "$(jq -r .remote_branch_deleted <<<"$out")"

# The issue's reads: 1 finds it closed, 2 and 3 the claim, 4 confirms the
# ready-for-agent removal. Only a read that answered absent confirms it (#636).
closed_issue() {
  printf 'me\n' > "$SHIP_FAKE/host_identity.1.json"
  printf '{"number":9,"state":"closed","assignees":[],"labels":["ready-for-agent"]}\n' > "$SHIP_FAKE/host_issue_get.1.json"
}
reset; pr 1 merged "$A"; closed_issue
: > "$SHIP_FAKE/host_issue_get.4.fail"
out=$(run 7 9 "$A" 2>/dev/null); rc=$?
check_rc "a merge whose label read failed exits 1" 1 "$rc"
check "and does not report ready-for-agent removed" false "$(jq -r .ready_for_agent_removed <<<"$out")"

reset; pr 1 merged "$A"; closed_issue
printf '{"number":9,"state":"closed","assignees":[],"labels":[]}\n' > "$SHIP_FAKE/host_issue_get.4.json"
out=$(run 7 9 "$A" 2>/dev/null); rc=$?
check_rc "a merge whose label read answered absent exits 0" 0 "$rc"
check "and reports ready-for-agent removed" true "$(jq -r .ready_for_agent_removed <<<"$out")"

# The tracker can spell the identity in another case (#1485): the claim is
# still this identity's, so the merge unassigns it.
reset; pr 1 merged "$A"; closed_issue
printf 'me@contoso.com\n' > "$SHIP_FAKE/host_identity.1.json"
printf '{"number":9,"state":"closed","assignees":["Me@Contoso.com"],"labels":[]}\n' > "$SHIP_FAKE/host_issue_get.2.json"
printf '{"number":9,"state":"closed","assignees":[],"labels":[]}\n' > "$SHIP_FAKE/host_issue_get.3.json"
# The released claim's nonce goes with it, from the --worktree checkout the
# release ran for, not the directory merge was started in.
git -C "$repo" worktree add -q --detach "$work/wt9" HEAD
wtn=$(git -C "$work/wt9" rev-parse --absolute-git-dir)/ship-claim-9
mainn=$(git -C "$repo" rev-parse --absolute-git-dir)/ship-claim-9
echo abc > "$wtn"; echo def > "$mainn"
out=$(run 7 9 "$A" --worktree "$work/wt9" 2>/dev/null)
check "a claim spelled in another case is unassigned" 1 "$(grep -c '^host_issue_unassign' "$SHIP_FAKE/calls")"
check "and reported released" true "$(jq -r .claim_released <<<"$out")"
check "the --worktree checkout's nonce is removed, the start directory's kept" "no yes" \
  "$([ -f "$wtn" ] && echo yes || echo no) $([ -f "$mainn" ] && echo yes || echo no)"
rm -f "$mainn"; git -C "$repo" worktree remove --force "$work/wt9"

# --- #1204: the three refusals, each before the host's merge call ----------------

reset; push_at "$A"; pr 1 open "$A"
printf '[{"name":"build","status":"pending"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check_rc "a head with a check still running is refused" 1 "$rc"
check "the refusal names the check and its state" "checks-unsettled: build: pending" "$(jq -r .error <<<"$out")"
check "and names its remedy: ci-wait again, a red check to the fix loop" true "$(jq -r .remedy <<<"$out" | grep -q 'ci-wait' && echo true)"
no_merge "a running check"

reset; push_at "$A"; pr 1 open "$A"
printf '[{"name":"build","status":"failure"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check_rc "a head whose newest run of a check failed or was cancelled is refused" 1 "$rc"
check "the refusal reads checks-unsettled: build: failure" "checks-unsettled: build: failure" "$(jq -r .error <<<"$out")"
no_merge "a failed check"

# A check run and a commit status of one name answer two rows (#1343): a green
# row does not hide a red one, and two red rows of a name read as one.
reset; push_at "$A"; pr 1 open "$A"
printf '[{"name":"build","status":"failure"},{"name":"build","status":"success"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check "a red row beside a green row of its name is refused" "1 checks-unsettled: build: failure" "$rc $(jq -r .error <<<"$out")"
no_merge "a red row beside a green one"
reset; push_at "$A"; pr 1 open "$A"
printf '[{"name":"build","status":"failure"},{"name":"build","status":"failure"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(run 7 none "$A" 2>/dev/null)
check "a name red in two rows is named once" "checks-unsettled: build: failure" "$(jq -r .error <<<"$out")"

# A body edit after a green ci-wait re-fires a workflow: the merge call's own read sees it.
reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
printf '[{"name":"build","status":"pending"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
printf '[{"name":"build","status":"success"}]\n' > "$SHIP_FAKE/host_pr_checks.2.json"
run 7 none "$A" >/dev/null 2>&1; rc1=$?
rm -f "$SHIP_FAKE/host_pr_get.2.json"; pr 1 open "$A"; pr 2 merged "$A"
run 7 none "$A" >/dev/null 2>&1; rc2=$?
check "an edit-fired check refuses the first call, and the settled re-read merges" "1 0" "$rc1 $rc2"

# A partial row is no verdict: the grader must not read past it into an empty answer.
reset; push_at "$A"; pr 1 open "$A"
printf '[1]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
run 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "a checks answer holding a malformed row is a tooling error" 2 "$rc"
no_merge "a malformed check row"

profile $'## CI\n\nLegs: build: the build\nNo-checks legal: no'
reset; push_at "$A"; pr 1 open "$A"
printf '[{"name":"other","status":"success"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check_rc "a profile leg with no check on the head is refused" 1 "$rc"
check "and reads missing" "checks-unsettled: build: missing" "$(jq -r .error <<<"$out")"
no_merge "a missing leg"

profile $'## CI\n\nLegs: build: the build\nNo-checks legal: yes'
reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
printf '[]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
run 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "a missing leg the profile calls legal merges" 0 "$rc"

profile $'## CI\n\nLegs: build: the build\nNo-checks legal: no'
reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
printf '[{"name":"build (linux)","status":"success"},{"name":"unlisted","status":"failure"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
run 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "a matrix job counts for its leg and a check no leg names is left alone, as ci-wait reads it" 0 "$rc"
no_profile

reset; push_at "$A"; pr 1 open "$A"
mkdir -p "$rr/ship-u"; : > "$rr/ship-u/run.md"
out=$(runas u 7 none "$A" 2>/dev/null); rc=$?
check_rc "a Run file with no admission record is refused" 1 "$rc"
check "the refusal names the head and the missing record" true "$(err=$(jq -r .error <<<"$out"); grep -qF "no-gate-record: no clean gate verdict, merge word or waiver recorded for $A in " <<<"$err" && echo true)"
check "and names its remedy: admit the head" true "$(jq -r .remedy <<<"$out" | grep -q 'gate admit' && echo true)"
no_merge "no record"

# A clean admission compared the ship profile against the default branch
# (#1338), so it admits only a PR still based there.
mkdir -p "$rr/ship-k"; printf '## Merge admission\n- 10:00 %s clean\n' "$A" > "$rr/ship-k/run.md"
reset; push_at "$A"; pr 1 open "$A" release
printf '[{"name":"build","status":"success"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(runas k 7 none "$A" 2>/dev/null); rc=$?
check_rc "a clean admission on a PR retargeted off the default branch is refused" 1 "$rc"
check "the refusal names both bases" "base-retargeted: PR 7 targets release, but the clean gate compared the ship profile against main" "$(jq -r .error <<<"$out")"
check "and names its remedy: wait for the human's merge" true "$(jq -r .remedy <<<"$out" | grep -q 'gate admit human' && echo true)"
no_merge "a retargeted base"
reset; push_at "$A"; pr 1 open "$A" release; pr 2 merged "$A" release
printf '[{"name":"build","status":"success"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
run 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "the human's word admits a PR on another base" 0 "$rc"

reset; push_at "$A"; pr 1 open "$A"
mkdir -p "$rr/ship-w"; printf '## Merge admission\n```\n- 10:00 %s human\n```\n' "$A" > "$rr/ship-w/run.md"
runas w 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "an admission line inside a fence is an example, not a record" 1 "$rc"
no_merge "a fenced record"

reset; push_at "$A"; pr 1 open "$A"
out=$(runas nope 7 none "$A" 2>/dev/null); rc=$?
check_rc "a run with no Run file at all is refused" 1 "$rc"
no_merge "no Run file"

reset; push_at "$C"; pr 1 open "$C"
admit v "$A"
out=$(runas v 7 none "$C" 2>/dev/null); rc=$?
check_rc "a record for an older head does not admit a newer one" 1 "$rc"
check "and the refusal names the newer head" true "$(err=$(jq -r .error <<<"$out"); grep -qF "$C" <<<"$err" && echo true)"
check "and no merge call reaches the host" 0 "$(cat "$SHIP_FAKE/calls" 2>/dev/null | grep -c '^host_pr_merge')"

reset; push_at "$A"; pr 1 open "$A"
out=$(cd "$repo" && bash "$mech" 7 none "$A" 2>/dev/null); rc=$?
check_rc "merge none with no --run has no Run file to read and is a usage error" 2 "$rc"
no_merge "no --run"

# The sandbox marker plus a profile that does not say the lane merges.
sandbox() { ( cd "$repo" && CLAUDE_CODE_REMOTE=true bash "$mech" "$@" --run t ); }
profile $'## Cloud lane\n\nPR cap: 3\nBootstrap: None.'
reset; push_at "$A"; pr 1 open "$A"
out=$(sandbox 7 none "$A" 2>/dev/null); rc=$?
check_rc "a cloud sandbox whose profile has no Sandbox merge: line is refused" 1 "$rc"
check "the refusal names the lane" "cloud-sandbox: " "$(jq -r .error <<<"$out" | cut -c1-15)"
check "and names its remedy: post the summary for a human" true "$(jq -r .remedy <<<"$out" | grep -q 'a human merges' && echo true)"
no_merge "a sandbox with no line"
profile $'## Cloud lane\n\nPR cap: 3\nSandbox merge: no\nBootstrap: None.'
reset; push_at "$A"; pr 1 open "$A"
sandbox 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "a cloud sandbox whose profile says no is refused" 1 "$rc"
no_merge "a sandbox that says no"
reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
run 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "the same profile outside a sandbox merges on a clean gate as before" 0 "$rc"
profile $'## Cloud lane\n\nPR cap: 3\nSandbox merge: yes\nBootstrap: None.'
reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
sandbox 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "a cloud sandbox whose profile says yes merges" 0 "$rc"
# The profile is the main checkout's: a feature worktree that grants itself the merge is refused.
profile $'## Cloud lane\n\nPR cap: 3\nSandbox merge: no\nBootstrap: None.'
g worktree add -q -b feat-y "$work/feat" "$A"
mkdir -p "$work/feat/docs/agents"; printf '## Cloud lane\n\nSandbox merge: yes\n' > "$work/feat/docs/agents/ship.md"
reset; push_at "$A"; pr 1 open "$A"
(cd "$work/feat" && CLAUDE_CODE_REMOTE=true bash "$mech" 7 none "$A" --worktree "$work/feat" --run t) >/dev/null 2>&1; rc=$?
check_rc "a feature branch that says Sandbox merge: yes itself does not admit its own merge" 1 "$rc"
no_merge "a self-granted sandbox merge"
profile $'## Cloud lane\n\n```text\nSandbox merge: yes\n```'
reset; push_at "$A"; pr 1 open "$A"
sandbox 7 none "$A" >/dev/null 2>&1; rc=$?
check_rc "a Sandbox merge: yes inside a fence is an example, not the line" 1 "$rc"
no_merge "a fenced sandbox line"
no_profile

# --- #1342: freshness is the gated head against the freshly fetched PR target ----
# A checkout with unpushed commits must not vouch for a published head that is
# behind, a PR is judged against its own target, and a failed fetch refuses.
r2=$work/repo2; git clone -q "$origin" "$r2"
g2() { git -C "$r2" -c user.name=t -c user.email=t@t "$@"; }
sd() { git -C "$work/seed" -c user.name=t -c user.email=t@t "$@"; }
prb() { jq -n --arg s "$2" --arg h "$3" --arg r "$4" --arg b "$5" '{number: 7, title: "fix: x", head_sha: $h,
          head_ref: $r, base_ref: $b, state: $s}' > "$SHIP_FAKE/host_pr_get.$1.json"; }
run2() { ( cd "$r2" && bash "$mech" "$@" --run s2 ); }
no_merge2() { check "$1: no merge call reaches the host" 0 "$(cat "$SHIP_FAKE/calls" 2>/dev/null | grep -c '^host_pr_merge')"; }

g2 switch -q -c fix/s origin/main
g2 commit -q --allow-empty -m "published head"; H1=$(g2 rev-parse HEAD)
g2 push -q origin fix/s
sd commit -q --allow-empty -m "the target moves"; sd push -q "$origin" main
g2 fetch -q origin; g2 merge -q --no-edit origin/main; L=$(g2 rev-parse HEAD)
rr2=$(cd "$r2" && bash -c 'source "$1"; ship_record_root' _ "$(dirname "$mech")/_lib.sh") || exit 2
admit2() { mkdir -p "$rr2/ship-s2"; : >> "$rr2/ship-s2/run.md"; ( cd "$r2" && bash "$runfm" gate admit human --head "$1" --issue s2 >/dev/null 2>&1 ); }
admit2 "$H1"; admit2 "$L"

reset; prb 1 open "$H1" fix/s main
out=$(run2 7 none "$H1" 2>/dev/null); rc=$?
check_rc "a published head behind its target is refused although the checkout caught up by an unpushed commit" 1 "$rc"
check "the refusal names the commits behind" "stale-base: behind 1 on origin/main" "$(jq -r .error <<<"$out")"
check "and names its remedy: merge the base in" true "$(jq -r .remedy <<<"$out" | grep -q 'merge the base in' && echo true)"
no_merge2 "a behind published head"
check "and the branch stays on origin" "$H1" "$(git -C "$origin" rev-parse refs/heads/fix/s)"

# A PR targeting a branch other than the default is judged against that target.
g2 switch -q -c fix/t origin/main
g2 commit -q --allow-empty -m "head on main"; H2=$(g2 rev-parse HEAD); g2 push -q origin fix/t
sd switch -q -c release main; sd pull -q "$origin" main 2>/dev/null
sd commit -q --allow-empty -m "release only"; sd push -q "$origin" release; sd switch -q main
g2 fetch -q origin; admit2 "$H2"
reset; prb 1 open "$H2" fix/t release
out=$(run2 7 none "$H2" 2>/dev/null); rc=$?
check_rc "a PR targeting release is judged against release, not the default" 1 "$rc"
check "the refusal names release" "stale-base: behind 1 on origin/release" "$(jq -r .error <<<"$out")"
no_merge2 "a behind release target"

# A failed fetch of the target refuses: the cached ref is not an answer.
git -C "$r2" remote set-url origin "$work/github.com/owner/nowhere.git"
reset; prb 1 open "$L" fix/s main
out=$(run2 7 none "$L" 2>/dev/null); rc=$?
check_rc "a failed fetch of the target refuses the merge as a tooling error" 2 "$rc"
check "the refusal names the fetch" "cannot fetch origin/main" "$(jq -r .error <<<"$out" | cut -c1-24)"
no_merge2 "a failed fetch"
git -C "$r2" remote set-url origin "$origin"

# A gated head that has seen every commit on its freshly fetched target merges.
g2 push -q -f origin "$L:refs/heads/fix/s"
reset; prb 1 open "$L" fix/s main; prb 2 merged "$L" fix/s main
out=$(run2 7 none "$L" 2>/dev/null); rc=$?
check_rc "a gated head that has seen the fetched target merges" 0 "$rc"
check "and the gated head reaches the host's merge call" "host_pr_merge${T}7${T}fix: x (#7)${T}$L" "$(grep '^host_pr_merge' "$SHIP_FAKE/calls")"

finish
