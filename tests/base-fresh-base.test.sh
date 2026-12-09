#!/usr/bin/env bash
# base-fresh measures against the base it is given, so an audit of a PR into a
# non-default base (`release`) reads that PR's own base, not origin/HEAD. With
# no argument it still measures origin/HEAD, which ship's own phase 5 relies on.
# Driven end to end over a throwaway bare origin under the OS temp dir.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
base_fresh="$PWD/skills/ship-run/scripts/base-fresh.sh"

tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }
{
  g init -q --bare "$tmp/origin.git"
  g clone -q "$tmp/origin.git" "$tmp/w"
  cd "$tmp/w"
  g commit -q --allow-empty -m init && g push -q origin main
  git remote set-head origin main
  g checkout -q -b release main && g commit -q --allow-empty -m r1 && g push -q origin release
  # into-release: current with release's tip; main then moves one commit.
  g checkout -q -b fix/into-release-1 release && g commit -q --allow-empty -m a
  # behind-release: branched off main, so it has neither release commit, yet is
  # current with main once main moves.
  g checkout -q -b fix/behind-release-2 main && g commit -q --allow-empty -m b
  g checkout -q release && g commit -q --allow-empty -m r2 && g push -q origin release
  g checkout -q main && g commit -q --allow-empty -m m1 && g push -q origin main
  g checkout -q fix/behind-release-2 && g merge -q --no-edit origin/main
  g checkout -q fix/into-release-1 && g merge -q --no-edit origin/release
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }

# Current with release, behind main: the base it is given says fresh.
out=$("$base_fresh" --base origin/release 2>/dev/null); rc=$?
check_rc "current with the given base exits fresh" 0 "$rc"
check "the verdict names the given base" origin/release "$(jq -r .base <<<"$out")"
check "nothing is behind the given base" 0 "$(jq .behind <<<"$out")"

# The same branch with no argument is measured against origin/HEAD, as before.
out=$("$base_fresh" 2>/dev/null); rc=$?
check_rc "with no argument it still measures origin/HEAD" 1 "$rc"
check "with no argument the base is origin/main" origin/main "$(jq -r .base <<<"$out")"

# Behind release, current with main: the given base counts both release commits.
g checkout -q fix/behind-release-2
out=$("$base_fresh" --base origin/release 2>"$tmp/err"); rc=$?
check_rc "behind the given base exits behind" 1 "$rc"
check "behind is counted against the given base" 2 "$(jq .behind <<<"$out")"
check "the advice names the given base" \
  "branch has not seen these commits on origin/release; merge origin/release in, which keeps cited commit SHAs reachable, and re-run:" \
  "$(head -1 "$tmp/err")"
out=$("$base_fresh" 2>/dev/null); rc=$?
check_rc "the same branch reads fresh against origin/HEAD" 0 "$rc"

# An unknown base is tooling, never a verdict.
out=$("$base_fresh" --base origin/nope 2>"$tmp/err"); rc=$?
check_rc "an unknown base exits 2" 2 "$rc"
check "an unknown base is an error, not a verdict" true "$(jq 'has("error") and (has("fresh") | not)' <<<"$out")"

# The base branch itself is refused, for the given base as for the default.
g checkout -q release
out=$("$base_fresh" --base origin/release 2>/dev/null); rc=$?
check_rc "HEAD being the given base is a tooling error" 2 "$rc"

# A flag with no value, or a stray argument, answers the usage line.
out=$("$base_fresh" --base 2>/dev/null); rc=$?
check_rc "--base with no value exits 2" 2 "$rc"
out=$("$base_fresh" extra 2>/dev/null); rc=$?
check_rc "a stray argument exits 2" 2 "$rc"

finish
