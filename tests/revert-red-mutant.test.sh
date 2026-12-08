#!/usr/bin/env bash
# skills/ship-run/scripts/revert-red.sh `--mutant <patch>`: a test whose subject
# file is new at its path (a refactor that moves a module) cannot be proved red by
# reverting that path, since the revert is only a missing file (#1584). The mutant
# patch breaks the subject in place instead, and the test must go red on the
# behaviour. Driven against a fixture repo whose `origin/HEAD` is set by hand.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

script=$PWD/skills/ship-run/scripts/revert-red.sh
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export TMPDIR=$T/tmp
mkdir "$TMPDIR"

repo=$T/repo
git init -q -b main "$repo"
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name t
git -C "$repo" config commit.gpgsign false
mkdir "$repo/tests"
echo base > "$repo/README"
git -C "$repo" add -A && git -C "$repo" commit -qm base
git -C "$repo" update-ref refs/remotes/origin/main HEAD
git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
# The moved module: new at this path, absent on the base.
printf '%s\n' 'moved() { echo n; }' > "$repo/moved.sh"
printf '%s\n' 'cd "$(dirname "$0")/.." || exit 2' 'source moved.sh' '[ "$(moved)" = n ]' > "$repo/tests/moved.test.sh"
printf '%s\n' 'cd "$(dirname "$0")/.." || exit 2' 'source moved.sh' '[ -n "$(type -t moved)" ]' > "$repo/tests/loose.test.sh"
printf '%s\n' 'helper() { :; }' > "$repo/helper.sh"
printf '%s\n' 'cd "$(dirname "$0")/.." || exit 2' 'source moved.sh' 'source helper.sh || exit 3' '[ "$(moved)" = n ]' > "$repo/tests/chain.test.sh"
git -C "$repo" add -A && git -C "$repo" commit -qm 'move the module'

# mkpatch <name> <old> <new>: a unified diff mutating moved.sh, made on a scratch copy.
mkpatch() {
  local f=$T/$1.patch
  (cd "$repo" && sed "s/$2/$3/" moved.sh > "$T/moved.mut" && diff -u --label a/moved.sh --label b/moved.sh moved.sh "$T/moved.mut" > "$f")
  printf '%s' "$f"
}
good=$(mkpatch good 'echo n' 'echo x')
noop=$(mkpatch noop 'echo n' 'echo n ')
printf '%s\n' '--- a/moved.sh' '+++ b/moved.sh' '@@ -1 +1 @@' '-nothing like it' '+x' > "$T/stale.patch"
printf '%s\n' '--- a/README' '+++ b/README' '@@ -1 +1 @@' '-base' '+changed' > "$T/other.patch"
printf '%s\n' '--- a/moved.sh' '+++ /dev/null' '@@ -1 +0,0 @@' '-moved() { echo n; }' > "$T/delete.patch"

rr() { (cd "$repo" && bash "$script" "$@" 2>"$T/err"); }
rc() { rr "$@" >/dev/null; printf '%s' "$?"; }

check_rc "reverting a path the fix added is only a missing file: refused" 1 "$(rc tests/moved.test.sh moved.sh)"
check "and the refusal names --mutant as the way out" yes \
  "$(grep -q -- '--mutant <patch>' "$T/err" && echo yes || echo no)"
check_rc "a mutant that breaks the new file's behaviour proves the test red" 0 "$(rc tests/moved.test.sh moved.sh --mutant "$good")"
check "its verdict reads red true and names the mutant" "true $good" \
  "$(rr tests/moved.test.sh moved.sh --mutant "$good" | jq -r '"\(.red) \(.mutant)"')"
check_rc "a mutant the test does not notice stays green: refused" 1 "$(rc tests/loose.test.sh moved.sh --mutant "$good")"
check_rc "a mutant that changes nothing stays green: refused" 1 "$(rc tests/moved.test.sh moved.sh --mutant "$noop")"
check_rc "a mutant that deletes the file is a missing-module red: refused" 1 "$(rc tests/moved.test.sh moved.sh --mutant "$T/delete.patch")"
check "and says so" yes "$(grep -q 'names moved.sh as missing' "$T/err" && echo yes || echo no)"
printf '%s\n' '--- a/moved.sh' '+++ b/moved.sh' '@@ -1 +1 @@' '-moved() { echo n; }' '+moved() { echo n; } ' '--- a/helper.sh' '+++ /dev/null' '@@ -1 +0,0 @@' '-helper() { :; }' > "$T/two.patch"
check_rc "a mutant whose red names another file it deleted as missing is refused" 1 "$(rc tests/chain.test.sh moved.sh --mutant "$T/two.patch")"
check "and the refusal names that file" yes "$(grep -q 'names helper.sh as missing' "$T/err" && echo yes || echo no)"
printf '%s\n' '--- a/moved.sh' '+++ b/moved.sh' '@@ -1 +1 @@' '-moved() { echo n; }' '+moved() { echo n; } ' '--- a/tests/moved.test.sh' '+++ b/tests/moved.test.sh' '@@ -3 +3 @@' '-[ "$(moved)" = n ]' '+exit 1' > "$T/self.patch"
check_rc "a mutant that edits the test itself is tooling" 2 "$(rc tests/moved.test.sh moved.sh --mutant "$T/self.patch")"
check "and says it breaks the subject, not the test" yes "$(grep -q 'a mutant breaks the subject, not the test' "$T/err" && echo yes || echo no)"
check_rc "a mutant that does not apply at HEAD is tooling" 2 "$(rc tests/moved.test.sh moved.sh --mutant "$T/stale.patch")"
check "and says it does not apply" yes "$(grep -q 'does not apply at HEAD' "$T/err" && echo yes || echo no)"
check_rc "a mutant that touches no listed path is tooling" 2 "$(rc tests/moved.test.sh moved.sh --mutant "$T/other.patch")"
check "and names the path it leaves alone" yes "$(grep -q 'does not touch moved.sh' "$T/err" && echo yes || echo no)"
check_rc "a mutant file that does not exist is tooling" 2 "$(rc tests/moved.test.sh moved.sh --mutant "$T/none.patch")"
check "and says it is no file" yes "$(grep -q 'is no file' "$T/err" && echo yes || echo no)"
check_rc "--mutant with no value is tooling" 2 "$(rc tests/moved.test.sh moved.sh --mutant)"
check "and prints the usage line" yes "$(grep -q 'usage: revert-red' "$T/err" && echo yes || echo no)"
check_rc "--mutant beside --fix is tooling" 2 "$(rc tests/moved.test.sh moved.sh --fix HEAD --mutant "$good")"
check "and says to give one" yes "$(grep -q 'give one' "$T/err" && echo yes || echo no)"
check "the working tree is untouched" "$(cat "$repo/moved.sh")" "moved() { echo n; }"

finish
