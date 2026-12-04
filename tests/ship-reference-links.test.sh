#!/usr/bin/env bash
# Every ship reference SKILL.md does not link opens with a "Read this file only"
# line inside its first ten lines: a file reached only through another reference
# is a branch a run takes on a condition, and the line names that condition, so
# a run that never meets it never pays for the read (#1489).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

# unmarked <skill dir>: each reference SKILL.md does not link and that opens with
# no read-only-when line, one per line.
unmarked() {
  local f b
  for f in "$1"/reference/*.md; do
    b=${f##*/}
    grep -qF "](reference/$b" "$1/SKILL.md" && continue
    grep -q '^Read this file only' <<<"$(head -n 10 "$f")" || printf '%s\n' "$b"
  done
}

check "every reference SKILL.md does not link says when to read it" "" "$(unmarked skills/ship-run)"

tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/reference"
printf 'See [a](reference/a.md).\n' > "$tmp/SKILL.md"
printf '# A\n' > "$tmp/reference/a.md"
printf '# B\n\nSee [a](a.md).\n' > "$tmp/reference/b.md"
printf '# C\n\nRead this file only when C applies.\n' > "$tmp/reference/c.md"
check "a reference linked only from another, with no such line, is named" "b.md" "$(unmarked "$tmp")"
finish
