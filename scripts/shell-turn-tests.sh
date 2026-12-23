#!/usr/bin/env bash
# The turn rung's shell row (scripts/check.sh TURN_ROWS): run the tests an edit
# to shell code can break. An edited tests/*.test.sh selects itself; any other
# .sh selects every tests/*.test.sh whose text names its basename, and ship's
# _lib.sh and each piece in its lib/ directory select the tests naming
# `_lib.sh`, and a piece in a `<script>.d/` directory the tests naming
# `<script>.sh`, since a piece is sourced, not named. A deleted test selects
# nothing: there is no file left to run. A file no test names selects
# nothing and is no failure. The selection runs through tests/run.sh, not the
# files directly, because the runner is what puts the host stub in front of PATH.
#
#   scripts/shell-turn-tests.sh [--list] <file.sh>...
#
# stdout: tests/run.sh's report; with --list, the selected files, one per line
# exit: tests/run.sh's, 0 when nothing is selected, 2 when the repo root or the
#       test files cannot be read (a grep error is never read as "nothing named"),
#       or an argument is not a `.sh` path: a branch name such as `main` is a word
#       in many tests, so its answer would be a wrong selection, not an empty one
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

list=''
[ "${1:-}" = --list ] && { list=1; shift; }

for f; do
  case $f in
    *.sh) ;;
    *) printf 'not a .sh path: %s\n' "$f" >&2; exit 2 ;;
  esac
done

selected=''
for f; do
  case $f in
    tests/*.test.sh) [ -f "$f" ] && selected="$selected$f"$'\n'; continue ;;
    skills/ship-run/scripts/lib/*.sh) name=_lib.sh ;;
    *.d/*.sh) d=${f%/*}; name=${d##*/}; name=${name%.d}.sh ;;
    *) name=${f##*/} ;;
  esac
  hits=$(grep -lF -- "$name" tests/*.test.sh); [ $? -le 1 ] || exit 2
  selected="$selected$hits"$'\n'
done
selected=$(printf '%s' "$selected" | sort -u | sed '/^$/d')

[ -n "$selected" ] || exit 0
if [ -n "$list" ]; then printf '%s\n' "$selected"; exit 0; fi
IFS=$'\n' read -r -d '' -a files <<< "$selected"
exec bash tests/run.sh "${files[@]}"
