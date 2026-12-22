#!/usr/bin/env bash
# merge on a `clean` admission over the Host fake (#1484): the record is the
# clean gate's verdict, so merge re-reads it with `run-file gate clean` over the
# checks read just now. A covering check turned red after the admission, or a
# profile that leaves the merge to a human, holds the merge with no host merge
# call; a red check outside Legs: does not, unless a local check is deferred to
# CI: then each deferred check is a raw hold, grouped by the red check in the
# line a human reads (#1658). `gate summary` also names a merge this run cannot
# make, a Codex run's or a cloud sandbox's, before anyone is asked for it.
# Turn check: names merge.sh, run-file.sh and _lib.sh, whose fixture lives in tests/merge-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/merge-lib.sh

# The clean gate grades the profile committed at the head against the base, so
# both carry it: main gets the profile, and the head H merges main in.
setup_profile() { # setup_profile <Merge: value>
  profile "$(printf '## CI\n\nLegs:\n  build: the build\nNo-checks legal: no\n\n## Reviewers\n\nNone.\n\n## PR\n\nMerge: %s' "$1")"
  g switch -q main && g add docs/agents/ship.md && g commit -q -m "profile $1" && g push -q origin main \
    && g remote set-head origin main && g switch -q fix/x && g merge -q --no-edit main && H=$(g rev-parse HEAD)
}
# A Run file the clean gate reads as clean at H, admitted clean when the gate
# says so.
clean_run() { # clean_run <slug>
  mkdir -p "$rr/ship-$1"
  printf '%s\n' '# ship run' "- [x] 4 · Docs-sync + self-review (10:00→10:05)" '## Local gate' \
    "- 10:06 $H pass {\"secrets\":\"pass\"}" '## Evidence' 'Round: self-review 1: no findings' \
    'Stop: self-review: tree unchanged' > "$rr/ship-$1/run.md"
}
green() { printf '[{"name":"build","status":"success"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"; }
admit_clean() { # admit_clean <slug>: rc of `gate admit clean` over a green answer at H
  printf '{"status":"green","head_sha":"%s","checks":[{"name":"build","status":"success"}]}\n' "$H" > "$work/ci.json"
  ( cd "$repo" && bash "$runfm" gate admit clean "$work/ci.json" --head "$H" --issue "$1" >/dev/null 2>&1 )
}
merges() { [ "$(grep -c '^host_pr_merge' "$SHIP_FAKE/calls" 2>/dev/null)" = 1 ] && echo 1 || echo 0; }

# A Default profile: the admission refuses, and a hand-written clean record
# does not merge either.
setup_profile Default.
clean_run d
admit_clean d; rc=$?
check_rc "a Default profile refuses gate admit clean" 1 "$rc"
check "and writes no admission" 0 "$(grep -c ' clean$' "$rr/ship-d/run.md")"
printf '## Merge admission\n- 10:07 %s clean\n' "$H" >> "$rr/ship-d/run.md"
reset; push_at "$H"; pr 1 open "$H"; pr 2 merged "$H"; green
out=$(runas d 7 none "$H" 2>/dev/null); rc=$?
check_rc "a clean record under a Default profile is refused" 1 "$rc"
err=$(jq -r .error <<<"$out")
check "the refusal names the merge policy" true "$(grep -q '^clean-gate-held: merge policy: ' <<<"$err" && echo true)"
check "and names its remedy: settle each hold, or admit the human's word" true "$(grep -q 'gate admit human' <<<"$(jq -r .remedy <<<"$out")" && echo true)"
check "and its ci-wait names the PR, head and run" true "$(grep -qF "ci-wait 7 --sha $H --save d" <<<"$(jq -r .remedy <<<"$out")" && echo true)"
check "no merge call reaches the host" 0 "$(merges)"

# An opted-in profile admits and merges.
setup_profile on-clean-gate
clean_run o
admit_clean o; rc=$?
check_rc "an on-clean-gate profile admits a clean gate" 0 "$rc"
reset; push_at "$H"; pr 1 open "$H"; pr 2 merged "$H"; green
runas o 7 none "$H" >/dev/null 2>&1; rc=$?
check_rc "and merges it" 0 "$rc"
check "with one merge call" 1 "$(merges)"

# The leg turns red on the unchanged head after the admission: held, no merge call.
reset; push_at "$H"; pr 1 open "$H"
printf '[{"name":"build","status":"failure"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(runas o 7 none "$H" 2>/dev/null); rc=$?
check_rc "a covering check red after admission holds the merge" 1 "$rc"
err=$(jq -r .error <<<"$out")
check "the refusal names the check" true "$(grep -qF 'CI build: failure' <<<"$err" && echo true)"
check "no merge call reaches the host" 0 "$(merges)"

# ci-wait answers at the first failed leg check (#1689): the answer it saves
# holds the clean gate, and neither admission merges past the pending check.
reset; push_at "$H"; pr 1 open "$H"; clean_run e; admit_clean e; admit h "$H"
printf '[{"name":"build (a)","status":"failure"},{"name":"build (b)","status":"pending"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(cd "$repo" && bash "${mech%/*}/ci-wait.sh" 7 --timeout 120 --save e 2>/dev/null)
check "the early answer is saved with its pending leg check" 'checks-failed ["build (b)"]' \
  "$(jq -r '[.status, (.pending_legs | tojson)] | join(" ")' "$rr/ship-e/ci-wait.json")"
out=$(cd "$repo" && bash "$runfm" gate admit clean "$rr/ship-e/ci-wait.json" --head "$H" --issue e 2>/dev/null); rc=$?
check_rc "the clean gate refuses the saved early answer" 1 "$rc"
check "holding on the failed and on the pending check" '["CI: checks-failed","CI build (a): failure","CI build (b): pending"]' "$(jq -c .held_by <<<"$out")"
out=$(runas e 7 none "$H" 2>/dev/null); rc=$?
check_rc "merge on an earlier clean admission refuses" 1 "$rc"
check "in the saved answer's words" 'clean-gate-held: CI: checks-failed; CI build (a): failure; CI build (b): pending' "$(jq -r .error <<<"$out")"
out=$(runas h 7 none "$H" 2>/dev/null); rc=$?
check_rc "merge on a human admission refuses too" 1 "$rc"
err=$(jq -r .error <<<"$out")
check "as unsettled checks" true "$(grep -q '^checks-unsettled: .*build (b): pending' <<<"$err" && echo true)"
check "no merge call reaches the host" 0 "$(merges)"

# A red check no leg names, with no local gate deferred to CI, does not hold it.
reset; push_at "$H"; pr 1 open "$H"; pr 2 merged "$H"
printf '[{"name":"build","status":"success"},{"name":"unlisted","status":"failure"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
runas o 7 none "$H" >/dev/null 2>&1; rc=$?
check_rc "an unrelated unlisted red check does not hold the merge" 0 "$rc"

# as <VAR=value>... <command>...: the command under those runtime markers alone.
as() { env -u CLAUDECODE -u CLAUDE_CODE_REMOTE -u CODEX_THREAD_ID -u CODEX_CI "$@"; }
# summary <slug> [<VAR=value>...]: `gate summary` on PR 7 as a Claude Code run,
# or under the runtime markers given, with the call log cleared first.
summary() {
  local s=$1; shift; : > "$SHIP_FAKE/calls"
  (cd "$repo" && as "${@:-CLAUDECODE=1}" bash "$runfm" gate summary 7 --issue "$s" 2>/dev/null)
}
ci_saved() { # ci_saved <slug> <checks json>: the answer `ci-wait --save` leaves beside the Run file
  jq -n --arg h "$H" --argjson c "$2" '{status: "green", head_sha: $h, checks: $c}' > "$rr/ship-$1/ci-wait.json"
}
line() { jq -r .clean_gate_held_by_line <<<"$1"; }
build='{"name":"build","status":"success"}' red='{"name":"extra: scan","status":"failure"}'

# Fourteen local checks deferred to CI beside one red unlisted check: 14 raw
# holds, one cause.
clean_run many
names=$(seq -f 'c%02g' 1 14)
gates=$(jq -Rnc '[inputs | {key: ., value: "deferred-to-ci"}] | from_entries + {secrets: "pass"}' <<<"$names")
sed "s/ pass {.*}/ pass $gates/" "$rr/ship-many/run.md" > "$work/many" && mv "$work/many" "$rr/ship-many/run.md"
listed=$(paste -sd, - <<<"$names" | sed 's/,/, /g')
grouped="14 local gate checks deferred-to-ci while CI extra: scan: failure ($listed)"
reset; pr 1 open "$H"; ci_saved many "[$build,$red]"
out=$(summary many)
check "one red unlisted check reads as one cause" "$grouped" "$(line "$out")"
check "and every raw hold stays in held_by" \
  "$(jq -Rnc '[inputs | "local gate " + . + ": deferred-to-ci while CI extra: scan: failure"]' <<<"$names")" "$(jq -c .held_by <<<"$out")"
ci_saved many "[$build,$red,{\"name\":\"slow\",\"status\":\"pending\"}]"
check "a second check outside the legs is its own cause" "$grouped; 14 local gate checks deferred-to-ci while CI slow: pending ($listed)" "$(line "$(summary many)")"
ci_saved many "[$build,$red,$red]"
check "a check reported twice names each local check once" "$grouped" "$(line "$(summary many)")"
ci_saved many '[]'
check "deferred checks CI reported nothing for read as one cause too" true \
  "$(grep -qF "14 local gate checks deferred-to-ci but CI reported no check to cover it ($listed)" <<<"$(line "$(summary many)")" && echo true)"
printf 'Override: codex said no\n' >> "$rr/ship-many/run.md"; ci_saved many "[$build,$red]"
check "a hold with another cause keeps its own words" "$grouped; override needed: codex said no" "$(line "$(summary many)")"
sed 's/"c0[2-9]":"[^"]*",//g; s/"c1[0-4]":"[^"]*",//g; /^Override/d' "$rr/ship-many/run.md" > "$work/one"
clean_run one; mv "$work/one" "$rr/ship-one/run.md"; ci_saved one "[$build,$red]"
check "a single hold is left as written" "local gate c01: deferred-to-ci while CI extra: scan: failure" "$(line "$(summary one)")"

# The merge's own re-read explains a late red the same way.
sed '/^Override/d' "$rr/ship-many/run.md" > "$work/many"; mv "$work/many" "$rr/ship-many/run.md"
printf '## Merge admission\n- 10:07 %s clean\n' "$H" >> "$rr/ship-many/run.md"
reset; push_at "$H"; pr 1 open "$H"; printf '[%s,%s]\n' "$build" "$red" > "$SHIP_FAKE/host_pr_checks.1.json"
out=$(runas many 7 none "$H" 2>/dev/null)
check "a merge refused on it names the one cause" "clean-gate-held: $grouped" "$(jq -r .error <<<"$out")"

# A merge this run cannot make is named with the summary, in the words `merge`
# refuses with, and costs no host call.
handoff() { jq -r '.handoff | if . == null then "null" else .reason + "|" + .remedy end' <<<"$1"; }
refusal() { jq -r '.error + "|" + .remedy' <<<"$1"; }
ci_saved o "[$build]"; reset; pr 1 open "$H"
out=$(summary o); calls=$(wc -l < "$SHIP_FAKE/calls")
check "a Claude Code run hands nothing off" null "$(handoff "$out")"
for marker in CODEX_THREAD_ID=t CLAUDE_CODE_REMOTE=true; do
  reset; push_at "$H"; pr 1 open "$H"
  out=$(summary o "$marker"); rc=$?
  check_rc "$marker: the clean gate still answers clean" 0 "$rc"
  check "$marker: no extra host call" "$calls" "$(wc -l < "$SHIP_FAKE/calls")"
  reset; push_at "$H"; pr 1 open "$H"; green
  ref=$(cd "$repo" && as "$marker" bash "$mech" 7 none "$H" --run o 2>/dev/null)
  check "$marker: the summary names the refusal merge would give" "$(refusal "$ref")" "$(handoff "$out")"
  check "$marker: merge still makes no merge call" 0 "$(merges)"
  reset; pr 1 open "$H"; ci_saved o "[{\"name\":\"build\",\"status\":\"failure\"}]"; out=$(summary o "$marker")
  check "$marker: a held gate hands off too, never as ready" "true false" \
    "$(jq -r '"\(.handoff != null and (.closing_line | startswith("Not ready: "))) \(.handoff.reason | test("ready"))"' <<<"$out")"
  ci_saved o "[$build]"; reset; pr 1 closed "$H"
  check "$marker: a closed PR hands nothing off" null "$(handoff "$(summary o "$marker")")"
  reset; push_at "$H"; pr 1 merged "$H"
  check "$marker: a merged PR hands nothing off" null "$(handoff "$(summary o "$marker")")"
  (cd "$repo" && as "$marker" bash "$mech" 7 none "$H" --run o >/dev/null 2>&1); rc=$?
  check_rc "$marker: and merge still finishes its recovery" 0 "$rc"
done
printf '\n## Cloud lane\n\nSandbox merge: yes\n' >> "$repo/docs/agents/ship.md"
reset; pr 1 open "$H"
check "a sandbox its profile lets merge hands nothing off" null "$(handoff "$(summary o CLAUDE_CODE_REMOTE=true)")"
g checkout -q -- docs/agents/ship.md

# A clean record retargeted off the default branch is still refused first (#1338).
reset; push_at "$H"; pr 1 open "$H" release; green
out=$(runas o 7 none "$H" 2>/dev/null); rc=$?
check "a retargeted clean admission names both bases" "base-retargeted: PR 7 targets release, but the clean gate compared the ship profile against main" "$(jq -r .error <<<"$out")"

# The merge policy is read from the main checkout, and a failed read is no
# policy: run from a linked worktree, an unreadable main profile is exit 2.
# Root reads a mode-000 file, so the case runs only as a non-root user.
if [ "$(id -u)" -ne 0 ]; then
  g worktree add -q --detach "$work/wt" "$H"
  chmod 000 "$repo/docs/agents/ship.md"
  out=$(cd "$work/wt" && bash "$runfm" gate clean "$work/ci.json" --head "$H" --file "$rr/ship-o/run.md" 2>&1); rc=$?
  chmod 644 "$repo/docs/agents/ship.md"; g worktree remove --force "$work/wt"
  check_rc "an unreadable main-checkout profile is a tooling error" 2 "$rc"
  check "naming the merge policy read" true "$(grep -qF 'cannot read the merge policy in ' <<<"$out" && echo true)"
fi

# The inline lane is the human's approval for its own PR, under any policy.
setup_profile Default.
clean_run i; printf 'Lane: inline\n' >> "$rr/ship-i/run.md"
admit_clean i; rc=$?
check_rc "an inline-lane run admits a clean gate under a Default profile" 0 "$rc"
reset; push_at "$H"; pr 1 open "$H"; pr 2 merged "$H"; green
runas i 7 none "$H" >/dev/null 2>&1; rc=$?
check_rc "and merges it" 0 "$rc"
finish
