#!/usr/bin/env bash
# merge under the profile's `Behind base:` line (#1731), over the Host fake:
# `merge` lands an admitted head behind its base when a trial merge has no
# conflict and names it in `behind_base`; `catch-up`, or no line, keeps the
# `stale-base` refusal. A conflict is refused either way, a trial merge that
# could not run is a tooling error, and only the main checkout's profile counts.
# Turn check: names merge.sh, run-file.sh and _lib.sh, whose fixture lives in tests/merge-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/merge-lib.sh

sd() { git -C "$work/seed" -c user.name=t -c user.email=t@t "$@"; }
# moves <branch> <file> <text>: origin's <branch> gains a commit writing <file>.
moves() { sd switch -q "$1" && printf '%s\n' "$3" > "$work/seed/$2" && sd add "$2" && sd commit -q -m "$2 on $1" && sd push -q "$origin" "$1" && sd switch -q main; }
line() { profile "$(printf '## PR\n\nTemplate: None.\nBehind base: %s' "$1")"; }
green() { printf '[{"name":"build","status":"success"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"; }
merge_calls() { cat "$SHIP_FAKE/calls" 2>/dev/null | grep -c '^host_pr_merge'; }
# drive <run> <head> [<base>]: the PR open at <head>, then read back merged.
drive() {
  reset; push_at "$2"; pr 1 open "$2" "${3:-main}"; pr 2 merged "$2" "${3:-main}"; green
  out=$(runas "$1" 7 none "$2" 2>"$work/err"); rc=$?
}
refused() { check "$1" "1 $2" "$rc $(jq -r .error <<<"$out")"; check "$1: no merge call" 0 "$(merge_calls)"; }

mkdir -p "$rr/ship-wv"; : > "$rr/ship-wv/run.md"
( cd "$repo" && bash "$runfm" gate admit waiver --ruling "waive: skip the catch-up" --head "$A" --issue wv >/dev/null 2>&1 )
# K writes the file the base also gains; A touches nothing.
g switch -q -c fix/k "$A"; printf 'ours\n' > "$repo/clash"; g add clash; g commit -q -m "ours"; K=$(g rev-parse HEAD); g switch -q fix/x
admit t "$K"

line merge
drive t "$A"
check_rc "a head level with its base merges" 0 "$rc"
check "and prints the fields it printed before the line existed" \
  '["base_updated","merged","remote_branch_deleted","screenshots_pruned"]' "$(jq -c keys <<<"$out")"

moves main clash theirs
moves main other more

for v in none catch-up merged; do
  if [ "$v" = none ]; then no_profile; else line "$v"; fi
  for s in t wv; do
    drive "$s" "$A"
    refused "Behind base $v, run $s: a behind head is refused" "stale-base: behind 2 on origin/main"
    check "Behind base $v, run $s: with the catch-up remedy" \
      "merge the base in, re-run the local gate and ci-wait 7 --save $s on the new head, then come back to the merge gate for gate summary" "$(jq -r .remedy <<<"$out")"
  done
  drive t "$K"
  refused "Behind base $v: a conflicting head is refused" "stale-base: behind 2 on origin/main"
done
profile "$(printf '## CI\n\nBehind base: merge\nLegs: None.\n\n## PR\n\n```\nBehind base: merge\n```')"
drive t "$A"
refused "the line outside ## PR or in a fence does not count" "stale-base: behind 2 on origin/main"

line merge
before=$(g for-each-ref refs/heads; g status --porcelain; g ls-files -s; g rev-parse HEAD; g worktree list)
drive t "$K"
refused "Behind base merge: a conflicting head is refused" "stale-base: behind 2 on origin/main, and it conflicts with the base"
check "with the catch-up remedy" true "$(grep -q '^merge the base in, ' <<<"$(jq -r .remedy <<<"$out")" && echo true)"
check "the trial merge leaves branches, index and worktrees unchanged" "$before" \
  "$(g for-each-ref refs/heads; g status --porcelain; g ls-files -s; g rev-parse HEAD; g worktree list)"

for s in t wv; do
  drive "$s" "$A"
  check_rc "run $s: a behind head with no conflict merges" 0 "$rc"
  check "run $s: at the gated head" "host_pr_merge${T}7${T}fix: x (#7)${T}$A" "$(grep '^host_pr_merge' "$SHIP_FAKE/calls")"
  check "run $s: behind_base names the count and the base" '{"behind":2,"base":"origin/main"}' "$(jq -c .behind_base <<<"$out")"
done

# A merge call that did not land waived nothing.
reset; push_at "$A"; pr 1 open "$A"; green
mkdir -p "$work/nosleep"; printf '#!/bin/sh\n' > "$work/nosleep/sleep"; chmod +x "$work/nosleep/sleep"
out=$(PATH=$work/nosleep:$PATH run 7 none "$A" 2>/dev/null); rc=$?
check "a merge the host did not take reports no behind_base" "1 false false" "$rc $(jq -r '"\(.merged) \(has("behind_base"))"' <<<"$out")"

drive none-recorded "$A"
check "no admission record is still no-gate-record" "1 no-gate-record 0" "$rc $(jq -r '.error | split(":")[0]' <<<"$out") $(merge_calls)"
for st in failure pending; do
  reset; push_at "$A"; pr 1 open "$A"; printf '[{"name":"build","status":"%s"}]\n' "$st" > "$SHIP_FAKE/host_pr_checks.1.json"
  out=$(run 7 none "$A" 2>/dev/null); rc=$?
  refused "a $st check is still refused" "checks-unsettled: build: $st"
done

# A trial merge that cannot run: exit 1 with no tree, as git answers for a
# commit it cannot read, and exit 128.
realgit=$(command -v git); mkdir -p "$work/bin"
for code in 1 128; do
  printf '#!/bin/sh\nfor a; do [ "$a" = merge-tree ] && { echo "merge-tree: not something we can merge" >&2; exit %s; }; done\nexec %s "$@"\n' "$code" "$realgit" > "$work/bin/git"
  chmod +x "$work/bin/git"
  reset; push_at "$A"; pr 1 open "$A"; green
  out=$(PATH=$work/bin:$PATH run 7 none "$A" 2>/dev/null); rc=$?
  check "a merge-tree that fails with $code is a tooling error, not a conflict" "2 cannot trial-merge $A with origin/main" "$rc $(jq -r .error <<<"$out")"
  check "and sends no merge call ($code)" 0 "$(merge_calls)"
done

# The PR's own base, freshly fetched: release gains the clash after the last fetch.
sd fetch -q "$origin"; sd switch -q -c release "$(git -C "$origin" rev-parse release)"; sd switch -q main
moves release apart more
drive t "$K" release
check_rc "a head that conflicts with main alone merges into release" 0 "$rc"
check "judged against release" '{"behind":1,"base":"origin/release"}' "$(jq -c .behind_base <<<"$out")"
moves release clash theirs
drive t "$K" release
refused "a conflict that just reached release is refused" "stale-base: behind 2 on origin/release, and it conflicts with the base"

# A feature branch's own profile grants nothing: the main checkout's is read.
no_profile
g worktree add -q --detach "$work/feature" "$A"
mkdir -p "$work/feature/docs/agents"; printf '## PR\n\nBehind base: merge\n' > "$work/feature/docs/agents/ship.md"
reset; push_at "$A"; pr 1 open "$A"; green
out=$( (cd "$work/feature" && bash "$mech" 7 none "$A" --run t --worktree "$work/feature") 2>/dev/null); rc=$?
refused "a line only the feature checkout carries is not read" "stale-base: behind 2 on origin/main"
g worktree remove --force "$work/feature"

# A clean admission: the head and the base carry the profile, then the base moves.
profile "$(printf '## CI\n\nLegs:\n  build: the build\nNo-checks legal: no\n\n## Reviewers\n\nNone.\n\n## PR\n\nMerge: on-clean-gate\nBehind base: merge')"
g switch -q main; g pull -q origin main; g add docs/agents/ship.md; g commit -q -m profile; g push -q origin main
g remote set-head origin main; g switch -q fix/x; g merge -q --no-edit main; H=$(g rev-parse HEAD)
mkdir -p "$rr/ship-o"
printf '%s\n' '# ship run' "- [x] 4 · Docs-sync + self-review (10:00→10:05)" '## Local gate' \
  "- 10:06 $H pass {\"secrets\":\"pass\"}" '## Evidence' 'Round: self-review 1: no findings' \
  'Stop: self-review: tree unchanged' > "$rr/ship-o/run.md"
printf '{"status":"green","head_sha":"%s","checks":[{"name":"build","status":"success"}]}\n' "$H" > "$work/ci.json"
( cd "$repo" && bash "$runfm" gate admit clean "$work/ci.json" --head "$H" --issue o >/dev/null 2>&1 ); rc=$?
check_rc "the clean gate admits the head" 0 "$rc"
sd pull -q "$origin" main; moves main later more
drive o "$H"
check "a clean admission merges behind its base" '0 {"behind":1,"base":"origin/main"}' "$rc $(jq -c .behind_base <<<"$out")"

finish
