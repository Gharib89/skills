#!/usr/bin/env bash
# ship_section and ship_profile_line (skills/ship-run/scripts/lib/section.sh):
# the one reader every profile and Run-file section goes through. A heading
# matches with trailing whitespace ignored, and a `## ` line inside a fenced
# block is example text that neither opens nor ends a section.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source skills/ship-run/scripts/_lib.sh

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
doc=$work/doc.md
printf '%s\n' '# Profile' '' '## PR  ' 'Template: real' '' '```md' '## CI' 'Template: fenced' '```' 'Body-check:   scripts/b.sh  ' \
  '## CI' 'Legs: check-full: the suite' '~~~' 'Legs: fenced' '~~~' '## PRs' 'Template: other' > "$doc"

check "a heading with trailing spaces opens its section, and a fenced heading neither opens nor ends one" \
  "$(printf '%s\n' 'Template: real' '' 'Body-check:   scripts/b.sh  ')" "$(ship_section PR "$doc")"
check "fenced lines are left out of a section" 'Legs: check-full: the suite' "$(ship_section CI "$doc")"
check "stdin reads the same as a file" "$(ship_section CI "$doc")" "$(ship_section CI < "$doc")"
check "a heading is matched whole, not as a prefix" 'Template: other' "$(ship_section PRs "$doc")"
check "an absent section prints nothing" '' "$(ship_section Host "$doc")"
check "a label line's value, whitespace trimmed" 'scripts/b.sh' "$(ship_profile_line PR Body-check "$doc")"
check "the first label line in the section, never a fenced one" 'real' "$(ship_profile_line PR Template "$doc")"
check "an absent label prints nothing" '' "$(ship_profile_line CI Template "$doc")"
ship_section PR "$work/missing" 2>/dev/null; check_rc "an unreadable file fails" 2 "$?"

# A Run-file note may quote a `<details>` line: it is plain text, never a record
# that hides the sections after it.
run=$work/run.md
printf '%s\n' '## Notes' 'Noted: <details><summary>log' '<details>' 'kept' '## Local gate' 'Verdict: pass' > "$run"
check "a <details> line is plain text in a section" "$(printf '%s\n' 'Noted: <details><summary>log' '<details>' 'kept')" \
  "$(ship_section Notes "$run")"
check "a heading after an unclosed <details> still opens its section" 'Verdict: pass' "$(ship_section "Local gate" "$run")"
printf '## CR\r\nLine: a\r\n## Tab\t\nLine: b\n' > "$run"
check "a heading ending in CR matches" 'a' "$(ship_profile_line CR Line "$run")"
check "a heading ending in a tab matches" 'b' "$(ship_profile_line Tab Line "$run")"
printf '%s\n' '## A' 'one' '##B' '### Sub' 'two' '## B' 'three' > "$run"
check "##x and ### lines stay inside a section" "$(printf '%s\n' one '##B' '### Sub' two)" "$(ship_section A "$run")"
printf '%s\n' '## A' 'one' '```' '## B' 'inside' > "$run"
check "an unclosed fence hides every later heading" 'one' "$(ship_section A "$run")"
check "a heading inside an unclosed fence is never found" '' "$(ship_section B "$run")"

# ship_unfenced_lines, the gates' pre-read: a fence goes out whole, closer
# included, so the section after it still reads; an open fence fails the read.
printf '%s\n' '## A' '~~~' '## B' '~~~' '## C' 'kept' > "$run"
check "a fence goes out whole, closer included" "$(printf '%s\n' '## A' '## C' kept)" "$(ship_unfenced_lines "$run")"
check "and the section after it still reads" kept "$(ship_unfenced_lines < "$run" | ship_section C)"
printf '%s\n' '## A' '```' 'open' > "$run"
ship_unfenced_lines "$run" >/dev/null; check_rc "an open fence fails the read" 1 "$?"
check "ship_unfenced admits an open fence" '## A' "$(ship_unfenced "$(cat "$run")")"

finish
