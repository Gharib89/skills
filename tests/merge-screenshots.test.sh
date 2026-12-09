#!/usr/bin/env bash
# merge prunes the PR's screenshots on `ship-screenshots` after the merge: the
# newest head's set stays, since the merged body links to it, and every older
# set goes (#1610). Over the Host fake and a local bare origin (tests/merge-lib.sh).
# Turn check: names merge.sh, screenshots.sh and lib/screenshots.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/merge-lib.sh
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check_rc "a merge with no ship-screenshots branch exits 0" 0 "$rc"
check "and has nothing to prune" true "$(jq -r .screenshots_pruned <<<"$out")"

shots=$PWD/skills/ship-run/scripts/screenshots.sh
mkdir -p "$work/shots" && printf 'png\n' > "$work/shots/home.png"
for h in "$A" "$C"; do
  ( cd "$repo" && bash "$shots" 7 push "$work/shots" --head "$h" --lead x >/dev/null 2>&1 )
done
reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
out=$(run 7 none "$A" 2>/dev/null); rc=$?
check_rc "a merge with screenshots for two heads exits 0" 0 "$rc"
check "and reports them pruned" true "$(jq -r .screenshots_pruned <<<"$out")"
check "only the newest head's set is left" "7/$C/home.png" "$(git -C "$origin" ls-tree -r --name-only ship-screenshots)"

finish
