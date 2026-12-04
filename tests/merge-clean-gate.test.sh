#!/usr/bin/env bash
# merge on a `clean` admission over the Host fake (#1484): the record is the
# clean gate's verdict, so merge re-reads it with `run-file gate clean` over the
# checks read just now. A covering check turned red after the admission, or a
# profile that leaves the merge to a human, holds the merge with no host merge
# call; a red check outside Legs: does not.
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

# A red check no leg names, with no local gate deferred to CI, does not hold it.
reset; push_at "$H"; pr 1 open "$H"; pr 2 merged "$H"
printf '[{"name":"build","status":"success"},{"name":"unlisted","status":"failure"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"
runas o 7 none "$H" >/dev/null 2>&1; rc=$?
check_rc "an unrelated unlisted red check does not hold the merge" 0 "$rc"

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
