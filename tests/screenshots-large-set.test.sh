#!/usr/bin/env bash
# screenshots: a set or a baseline list of several hundred pictures. Its JSON
# passes the 128 KiB Linux allows one argument (MAX_ARG_STRLEN), so the answer
# must not carry it on a command line, and its section passes what fits a PR
# body, so pictures give way to a folder link and then to names (#1747).
# Turn check: names screenshots.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/screenshots.sh
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
origin=$t/github.com/acme/app.git
git init -q --bare -b main "$origin"
git init -q -b main "$t/w" && git -C "$t/w" remote add origin "$origin"
git -C "$t/w" commit -q --allow-empty -m base && git -C "$t/w" push -q origin main
git -C "$t/w" remote set-head origin main
H1=1111111111111111111111111111111111111111
arg_max=131072 section_max=196608

pad() { printf '%*s' "$1" '' | tr ' ' "$2"; }
many() { # <dir> <name-length>: 300 PNG-named files
  local i p; p=$(pad "$2" n); mkdir -p "$1"
  for ((i = 100; i < 400; i++)); do echo "$i" > "$1/$p$i.png"; done
}
run() { (cd "$t/w" && bash "$mech" "$@"); }
over() { [ "$1" -gt "$2" ] && echo true || echo false; }
size() { wc -c < "$1"; }

# 1. Over one argument, still inside a PR body: every picture shows.
many "$t/s1" 140
out=$(run 7 push "$t/s1" --head "$H1" --lead "Many views." 2>"$t/err"); rc=$?
check_rc "a set whose list passes one argument's limit succeeds" 0 "$rc"
check "its list does pass that limit" true "$(over "$(jq -c .images <<<"$out" | wc -c)" "$arg_max")"
check "the answer lists every picture" 300 "$(jq '.images | length' <<<"$out")"
check "and the section shows every picture" 300 "$(grep -c '^!\[' "$t/s1.section.md")"

# 2. Over what fits a PR body: the run's set is one link to its folder.
many "$t/s2" 200
out=$(run 7 push "$t/s2" --head "$H1" --lead "Many views." 2>/dev/null); rc=$?
check_rc "a set too large for a PR body succeeds" 0 "$rc"
check "the answer still lists every picture" 300 "$(jq '.images | length' <<<"$out")"
commit=$(git -C "$origin" rev-parse ship-screenshots)
check "the section is the lead and a link to the pushed folder" \
  "$(printf 'Many views.\n\n300 screenshots from the run, too many to show here: [open the folder](https://github.com/acme/app/tree/%s/7/%s).' "$commit" "$H1")" \
  "$(cat "$t/s2.section.md")"
check "which holds every picture" 300 "$(git -C "$origin" ls-tree --name-only "$commit" "7/$H1/" | wc -l | tr -d ' ')"

# 3. A baseline list past both limits: named without pictures.
git -C "$t/w" checkout -q -b feat/many-1
d=e2e/$(pad 240 d)
many "$t/w/$d" 200
git -C "$t/w" add -A && git -C "$t/w" commit -q -m screens
head=$(git -C "$t/w" rev-parse HEAD)
mkdir "$t/s3" && echo a > "$t/s3/a.png"
out=$(run 8 push "$t/s3" --head "$head" --lead "Shell." --baselines "e2e/**/*.png" 2>/dev/null); rc=$?
check_rc "a large baseline list succeeds" 0 "$rc"
check "its list does pass one argument's limit" true "$(over "$(jq -c .baselines <<<"$out" | wc -c)" "$arg_max")"
check "the answer lists every baseline" 300 "$(jq '.baselines.added | length' <<<"$out")"
check "the section names every baseline without its picture, and still shows the run's one" "300 1" \
  "$(grep -c ', added$' "$t/s3.section.md") $(grep -c '!\[' "$t/s3.section.md")"
check "and fits" false "$(over "$(size "$t/s3.section.md")" "$section_max")"
out=$(run 8 push "$t/s2" --head "$head" --lead "Shell." --baselines "e2e/**/*.png" 2>/dev/null); rc=$?
check_rc "a large baseline list beside a large set succeeds" 0 "$rc"
check "and shows no picture, only the names and the folder link" "300 0 1" \
  "$(grep -c ', added$' "$t/s2.section.md") $(grep -c '!\[' "$t/s2.section.md") $(grep -c 'open the folder' "$t/s2.section.md")"
run 8 push "$t/s2" --head "$head" --lead "Shell." --baselines "e2e/**/*100.png" >/dev/null 2>&1
check "a large set beside one baseline is the folder link, and the baseline keeps its picture" "1 1 1" \
  "$(grep -c ', added$' "$t/s2.section.md") $(grep -c '!\[' "$t/s2.section.md") $(grep -c 'open the folder' "$t/s2.section.md")"
mkdir "$t/empty"
out=$(run 8 push "$t/empty" --head "$head" --lead "Shell." --baselines "e2e/**/*.png" 2>/dev/null); rc=$?
check_rc "a large baseline list with no PNG written succeeds" 0 "$rc"
check "its section names every baseline, without pictures" "300 0" \
  "$(grep -c ', added$' "$t/empty.section.md") $(grep -c '!\[' "$t/empty.section.md")"
check "and ends in Not taken" "Not taken: no PNG written." "$(tail -1 "$t/empty.section.md")"

# 4. Baseline names that alone pass what fits a PR body: the count line is left.
git -C "$t/w" checkout -q -b feat/many-2
for x in x y; do many "$t/w/e2e/$(pad 240 "$x")" 200; done
git -C "$t/w" add -A && git -C "$t/w" commit -q -m "more screens"
head=$(git -C "$t/w" rev-parse HEAD)
count='Changed screens: 900 added, 0 modified, 0 deleted. Too many to name here: see the changed files of the PR.'
out=$(run 9 push "$t/s3" --head "$head" --lead "Shell." --baselines "e2e/**/*.png" 2>/dev/null); rc=$?
check_rc "a baseline list too long to name succeeds" 0 "$rc"
check "the answer lists every baseline" 900 "$(jq '.baselines.added | length' <<<"$out")"
check "the section counts them and still shows the run's picture" "$count 1" \
  "$(sed -n 3p "$t/s3.section.md") $(grep -c '!\[' "$t/s3.section.md")"
run 9 push "$t/empty" --head "$head" --lead "Shell." --baselines "e2e/**/*.png" >/dev/null 2>&1
check "with no PNG written, the count line and Not taken are left" \
  "$(printf 'Shell.\n\n%s\n\nNot taken: no PNG written.' "$count")" "$(cat "$t/empty.section.md")"

finish
