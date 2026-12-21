#!/usr/bin/env bash
# The clean gate's covered head: a reviewer stop or a Verification result
# stamped at an earlier head still covers the PR head only through clean base
# merges, or, for a Verification with `Paths:`, through changes none of its
# globs match. Driven end to end over a real git history (a PR branch, a base
# that moves, clean and conflicting merges of it) and a fixture Run file; the
# mechanic reaches no host.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
m=${RUN_FILE_MECHANIC:-$PWD/skills/ship-run/scripts/run-file.sh}
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
echo "No findings." > "$tmp/local-report.md"
repo=$tmp/repo
f=$tmp/records/ship-covered/run.md
ci=$tmp/ci.json
mkdir -p "$tmp/records/ship-covered"
origin=$tmp/origin.git
g() { git -C "$repo" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
put() { mkdir -p "$(dirname "$repo/$1")" && printf '%s\n' "$2" > "$repo/$1" && g add "$1"; }

# main: c0. PR branch: the stamped commit. main moves on a file the PR never
# touches, then on the PR's own file, so one merge is clean and one conflicts.
# The gate grades the profile committed at the head against the fetched base
# and the checkout (#1338), so a profile change rebuilds the whole history with
# that profile in c0 and pushes main to a bare origin; each commit name below is
# then reassigned, and `history` re-stamps the case in flight (<f>, <ci>) to the new ones.
shas=(stamp clean_merge conflict_merge outside inside added removed offbase)
history() { # history: <$tmp/ship.md> in c0
  local v i old=()
  for v in "${shas[@]}"; do old+=("${!v:-}"); done
  rm -rf "$repo" "$origin"
  git init -q -b main "$repo"
  git init -q --bare -b main "$origin"
  g remote add origin "$origin"
  mkdir -p "$repo/docs/agents"; cp "$tmp/ship.md" "$repo/docs/agents/ship.md"; g add docs/agents/ship.md
  put skills/ship-run/SKILL.md one; put skills/index.md index; put skills/ship-run/reference/verify.md v; put feat.txt base
  g commit -q -m c0
  g checkout -q -b pr
  put feat.txt pr; g commit -q -m 'pr work'
  stamp=$(g rev-parse HEAD)
  g checkout -q main
  put other.txt main; g commit -q -m 'base moves'
  g checkout -q pr
  g merge -q --no-edit main
  clean_merge=$(g rev-parse HEAD)
  g checkout -q main
  put feat.txt main-side; g commit -q -m 'base edits the pr file'
  g checkout -q pr
  g merge -q --no-edit main >/dev/null 2>&1
  put feat.txt resolved; g commit -q --no-edit
  conflict_merge=$(g rev-parse HEAD)
  # Own commits after the stamp: one outside the Verification's Paths, one inside.
  g checkout -q -b own "$stamp"
  put notes.txt fix; g commit -q -m 'post-loop fix'
  outside=$(g rev-parse HEAD)
  put skills/ship-run/SKILL.md two; g commit -q -m 'skill prose'
  inside=$(g rev-parse HEAD)
  # A file its glob matches only at the head (added), or only at the stamp (deleted).
  g checkout -q -b added "$stamp"
  put skills/added.md new; g commit -q -m 'add a file'
  added=$(g rev-parse HEAD)
  g checkout -q -b removed "$stamp"
  g rm -q skills/index.md; g commit -q -m 'remove a file'
  removed=$(g rev-parse HEAD)
  # A clean merge of a branch that is not the base is no base merge.
  g checkout -q -b side "$stamp"
  put side.txt side; g commit -q -m 'side work'
  g checkout -q -b offbase "$stamp"
  g merge -q --no-edit side
  offbase=$(g rev-parse HEAD)
  g push -q origin main
  g remote set-head origin main
  for i in "${!shas[@]}"; do
    [ -z "${old[i]}" ] || [ ! -f "$f" ] || sed -i "s/${old[i]}/${!shas[i]}/g" "$f" "$ci"
  done
}

profile() { # profile [<Paths: line>]
  {
    printf '## PR\nMerge: on-clean-gate\n\n## CI\nLegs:\n  test: prove the change\n\n## Reviewers\n### primary\nTrigger: on-request\nFallback-for: None.\n\n## Verification\n### live\n'
    [ -z "${1:-}" ] || printf '%s\n' "$1"
    printf 'Also proven by CI: None.\n'
  } > "$tmp/ship.md"
  history
}
run() { # run <head> <reviewer stop> <verification result>
  printf '# ship run\n- [x] 4 · Docs-sync + self-review (10:00→10:05)\nRound: self-review 1: no findings\nStop: self-review: tree unchanged\n## Verification results\n- live: %s\n## Local gate\n- 10:00 %s pass {"tests":"pass","secrets":"pass"}\n## Review evidence\nRound: primary 1: dispositioned\nStop: primary: %s\n' \
    "$3" "$1" "$2" > "$f"
  jq -n --arg h "$1" '{status: "green", head_sha: $h, checks: [{name: "test", status: "success"}], legs: ["test"], missing_legs: [], failing: [], non_leg_failing: [], unlisted: [], waited_s: 0}' > "$ci"
}
gate() { (cd "$repo" && bash "$m" gate clean "$ci" --head "$1" --file "$f" 2>"$tmp/err"); }
holds() { # holds <case> <head> <reason>
  local answer
  answer=$(gate "$2")
  check "$1 holds" true "$(jq -r --arg r "$3" '.clean == false and (.held_by | index($r) != null)' <<<"$answer")"
}
passes() { check "$1 passes" '{"clean":true,"held_by":[]}' "$(gate "$2" | jq -c .)"; }
reviewer_stale() { printf 'reviewer primary: tree unchanged at %s, which does not cover head %s' "$1" "$2"; }
verif_stale() { printf 'verification live: pass at %s, which does not cover head %s' "$1" "$2"; }

profile
run "$stamp" "tree unchanged at $stamp" "pass at $stamp"
passes 'evidence stamped at the head' "$stamp"

# A reviewer stop stamped at an older head no longer covers the PR.
run "$outside" "tree unchanged at $stamp" "pass at $outside"
holds 'a reviewer stop before a post-loop fix' "$outside" "$(reviewer_stale "$stamp" "$outside")"
run "$offbase" "tree unchanged at $stamp" "pass at $offbase"
holds 'a reviewer stop before a clean merge of a non-base branch' "$offbase" "$(reviewer_stale "$stamp" "$offbase")"

# Clean base merges carry the coverage; a merge that resolved a conflict breaks it.
run "$clean_merge" "tree unchanged at $stamp" "pass at $stamp"
passes 'evidence stamped before a clean base merge' "$clean_merge"
run "$conflict_merge" "tree unchanged at $stamp" "pass at $stamp"
holds 'a reviewer stop before a conflict-resolving merge' "$conflict_merge" "$(reviewer_stale "$stamp" "$conflict_merge")"
holds 'a verification before a conflict-resolving merge' "$conflict_merge" "$(verif_stale "$stamp" "$conflict_merge")"
run "$conflict_merge" "tree unchanged at $clean_merge" "pass at $clean_merge"
holds 'evidence at a clean merge before a conflicting one' "$conflict_merge" "$(reviewer_stale "$clean_merge" "$conflict_merge")"

# A reviewer past its Cap: whose head moved through a conflict-resolving merge
# names the range a human reads to waive it, `<reviewed>..<head>` (#938); a
# clean base merge keeps the reading the local review gave.
pastcap_run() { # pastcap_run <head> <past-cap stamp>
  run "$1" "cap" "pass at $1"
  printf 'Round: primary 2: fixes pushed\nPast-cap: primary: tree unchanged at %s: local review %s: no findings\n' "$2" "$tmp/local-report.md" >> "$f"
}
sed -i 's/^Fallback-for: None.$/Cap: 2\n&/' "$tmp/ship.md"; history
pastcap_run "$conflict_merge" "$stamp"
holds 'a capped reviewer after a conflict merge names the range to read' "$conflict_merge" "reviewer primary: past cap 2, local review read $stamp, head moved: read $stamp..$conflict_merge"
pastcap_run "$clean_merge" "$stamp"
holds 'a capped reviewer after a clean base merge keeps the local review reading' "$clean_merge" "reviewer primary: past cap 2, local review read $stamp, no host reviewer read it"
pastcap_run "$conflict_merge" "$clean_merge"
holds 'the range starts at the local review head, not the first stamp' "$conflict_merge" "reviewer primary: past cap 2, local review read $clean_merge, head moved: read $clean_merge..$conflict_merge"
profile

# A Verification without Paths: holds on any break in coverage.
run "$outside" "tree unchanged at $outside" "pass at $stamp"
holds 'a verification without Paths: before a fix' "$outside" "$(verif_stale "$stamp" "$outside")"
# An owed proof's late record is held to the same head: a stale one still holds.
late() { (cd "$repo" && bash "$m" close 3 --result live=pass --head "$1" --file "$f" >/dev/null 2>&1); }
run "$outside" "tree unchanged at $outside" "owed at $outside"
sed -i 's/^- \[x\] 4 /- [x] 3 · Verify: live scoped to what changed (09:50→09:55)\n&/' "$f"
holds 'an owed proof stamped at the head' "$outside" 'verification live: owed'
late "$stamp"
holds 'an owed proof recorded at a head before a fix' "$outside" "$(verif_stale "$stamp" "$outside")"
late "$outside"
passes 'an owed proof recorded at the head' "$outside"
run "$outside" "tree unchanged at $outside" "pass at $stamp"
# With Paths:, only a changed file its globs match holds it.
profile 'Paths: skills/ship-run/SKILL.md, skills/ship-run/reference/**'
passes 'a verification whose Paths: no change matches' "$outside"
run "$inside" "tree unchanged at $inside" "pass at $stamp"
holds 'a verification whose Paths: a change matches' "$inside" "$(verif_stale "$stamp" "$inside")"
profile 'Paths: skills/*.md'
passes 'a single-star glob does not cross a directory' "$inside"
# A glob that matches no file, a typo or the sentinel spelling, proves nothing.
run "$outside" "tree unchanged at $outside" "pass at $stamp"
for p in 'Paths: None.' 'Paths: skill/ship/**' 'Paths: skills/ship-run/SKILL.md, skill/ship/**' 'Paths:  '; do
  profile "$p"
  holds "a verification whose '$p' matches no file" "$outside" "$(verif_stale "$stamp" "$outside")"
done
# A glob matching its file at one side only saw that file change.
profile 'Paths: skills/added.md'
run "$added" "tree unchanged at $added" "pass at $stamp"
holds 'a verification whose glob matches a file added since' "$added" "$(verif_stale "$stamp" "$added")"
profile 'Paths: skills/index.md'
run "$removed" "tree unchanged at $removed" "pass at $stamp"
holds 'a verification whose glob matches a file deleted since' "$removed" "$(verif_stale "$stamp" "$removed")"
# Near misses: an indented Paths: line is no Paths: line, and a stamp inside a
# longer word is no stamp.
profile '  Paths: skills/ship-run/SKILL.md'
run "$outside" "tree unchanged at $outside" "pass at $stamp"
holds 'a verification whose Paths: line is indented' "$outside" "$(verif_stale "$stamp" "$outside")"
profile
run "$stamp" "tree unchanged at ${stamp}g" "pass at $stamp"
holds 'a stop whose stamp runs into a longer word' "$stamp" "reviewer primary: tree unchanged at ${stamp}g"
# An abbreviated stamp covers the commit it resolves to; a stamp that only
# starts with the head resolves to nothing.
run "$stamp" "tree unchanged at ${stamp:0:7}" "pass at ${stamp:0:7}: ran it"
passes 'an abbreviated stamp of the head' "$stamp"
run "$stamp" "tree unchanged at ${stamp}0" "pass at $stamp"
holds 'a stop stamped at the head plus a digit' "$stamp" "$(reviewer_stale "${stamp}0" "$stamp")"
profile 'Paths: skills/ship-run/SKILL.md'
run "$outside" "tree unchanged at $outside" "pass at ${outside}0"
holds 'a verification stamped at the head plus a digit, under Paths:' "$outside" "$(verif_stale "${outside}0" "$outside")"
# A tab is whitespace between Paths: globs, like a blank.
profile $'Paths: notes.txt,\tskills/ship-run/SKILL.md'
run "$inside" "tree unchanged at $inside" "pass at $outside"
holds 'a verification whose tab-separated glob a change matches' "$inside" "$(verif_stale "$outside" "$inside")"
profile $'Paths: skills/index.md,\tskills/ship-run/SKILL.md'
run "$outside" "tree unchanged at $outside" "pass at $stamp"
passes 'a verification whose tab-separated globs no change matches' "$outside"
# An unknown stamp proves nothing.
profile
run "$stamp" "tree unchanged at $stamp" "pass at 1234567890abcdef"
holds 'a verification stamped at an unknown commit' "$stamp" "$(verif_stale 1234567890abcdef "$stamp")"
# An audit's suites (`run-file suite`) re-run after any base move: unlike a
# Verification, a clean base merge does not carry a suite's pass (#1601).
suite_run() { run "$1" "tree unchanged at $2" "pass at $2"; printf 'Suite: e2e: %s\n' "$3" >> "$f"; }
suite_run "$clean_merge" "$stamp" "pass at $stamp"
holds 'a suite passed before the base moved mid-audit' "$clean_merge" "suite e2e: pass at $stamp, not head $clean_merge: re-run it"
check 'while the live check that clean merge covers does not hold' false \
  "$(gate "$clean_merge" | jq -r '[.held_by[] | select(startswith("verification"))] != []')"
suite_run "$clean_merge" "$stamp" "pass at $stamp"; printf 'Suite: e2e: flaky at %s: exit 1 then 0: timeout\n' "$clean_merge" >> "$f"
passes 'a suite whose last run at the head was flaky' "$clean_merge"
suite_run "$clean_merge" "$clean_merge" "break at $clean_merge: exit 1 then 1: failed"
holds 'a suite that broke at the head' "$clean_merge" "suite e2e: break at $clean_merge"
suite_run "$clean_merge" "$clean_merge" "break at $stamp: exit 1 then 1: failed"; printf 'Suite: e2e: pass at %s\n' "$clean_merge" >> "$f"
passes 'a suite whose last run at the head passed' "$clean_merge"
# A self-review stopped `cap at <S>` is read by a host stop stamped at <S> or
# a head descending from it, whatever its stop word (#1045).
sr_capped='self-review: stopped at cap, its last fixes read by no reviewer'
lacks() { check "$1 does not hold the self-review" false "$(gate "$2" | jq -r --arg r "$sr_capped" '.held_by | index($r) != null')"; }
run "$outside" "cap at $outside" "pass at $outside"; printf 'Stop: self-review: cap at %s\n' "$stamp" >> "$f"
lacks 'a host cap stamped at a descendant of the self-review stamp' "$outside"
run "$outside" "tree unchanged at $stamp" "pass at $outside"; printf 'Stop: self-review: cap at %s\n' "$stamp" >> "$f"
lacks 'a stale tree-unchanged stop at the self-review stamp' "$outside"
holds 'and that stale stop keeps its own hold' "$outside" "$(reviewer_stale "$stamp" "$outside")"
run "$outside" "cap at $stamp" "pass at $outside"; printf 'Stop: self-review: cap at %s\n' "$outside" >> "$f"
holds 'a host stop stamped before the self-review stamp' "$outside" "$sr_capped"
run "$offbase" "cap at $offbase" "pass at $offbase"; printf 'Stop: self-review: cap at %s\n' "$outside" >> "$f"
holds 'a host stop on a head off the self-review stamp line' "$offbase" "$sr_capped"
run "$outside" "cap" "pass at $outside"; printf 'Stop: self-review: cap at %s\n' "$stamp" >> "$f"
holds 'an unstamped host stop' "$outside" "$sr_capped"
run "$outside" "cap at $outside" "pass at $outside"; printf 'Stop: self-review: cap\n' >> "$f"
holds 'an unstamped self-review cap keeps the settled-reviewer rule' "$outside" "$sr_capped"
run "$outside" "cap at $outside" "pass at $outside"; printf 'Stop: self-review: cap at 1234567890abcdef\n' >> "$f"
holds 'a self-review stamped at an unknown commit' "$outside" "$sr_capped"
# Trailing blanks or a carriage return leave a stamp the same head.
run "$clean_merge" "tree unchanged at $stamp"$' \r' "pass at $stamp"$' \r'
passes 'stamps with trailing blanks' "$clean_merge"
# A local branch named like the base does not stand in for it.
g branch origin/main "$stamp" 2>/dev/null
passes 'a walk beside a local branch named origin/main' "$clean_merge"
# A walk that cannot read the base is no verdict.
g symbolic-ref --delete refs/remotes/origin/HEAD
git -C "$origin" symbolic-ref HEAD refs/heads/gone # so the gate's own `set-head -a` finds none either
check_rc 'a walk with no origin/HEAD is unreadable' 2 "$(gate "$clean_merge" >/dev/null; echo $?)"
check 'the unreadable walk names what it needs' 1 "$(grep -cF "cannot read whether $stamp covers head $clean_merge: a read the walk needs failed (origin/HEAD, a commit's parents, the ancestry check, git merge-tree --write-tree)" "$tmp/err")"
finish
