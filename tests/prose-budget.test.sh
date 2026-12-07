#!/usr/bin/env bash
# scripts/prose-budget-check.sh: the prose budget on the skills' own documents.
# Each case builds a tree at the real relative paths under a fresh root, so a
# fixture differs from a tree inside the budget only in the overrun under test.
# The subject is the pair of thresholds, the `## Contents` selector and the list
# under it: both boundaries, the first-15-lines anchor, the heading anchor, the
# entry grammar in both directions, the empty glob and the path where the tooling
# itself fails.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

fixture=$(mktemp -d); trap 'rm -rf "$fixture"' EXIT

# <n>: n lines of body.
body() { local i=1; while [ "$i" -le "$1" ]; do printf 'line %s\n' "$i"; i=$((i + 1)); done; }
# <n>: n words on one line, so a case on the word budget has no line count to lean on.
words() { local i=1; while [ "$i" -le "$1" ]; do printf 'w '; i=$((i + 1)); done; printf '\n'; }

# <case>: a root with an in-budget skill; prints its path. Later helpers add to it.
tree() {
  local d="$fixture/$1"; rm -rf "$d"
  mkdir -p "$d/skills/ship-run/reference" || return 1
  body 10 > "$d/skills/ship-run/SKILL.md"
  printf '%s' "$d"
}
rc_of()  { bash scripts/prose-budget-check.sh "$1" >/dev/null 2>&1; printf '%s' "$?"; }
out_of() { bash scripts/prose-budget-check.sh "$1" 2>/dev/null; }

# The real tree, so prose that outgrows the budget fails a case here rather
# than leaving every synthetic fixture green.
check_rc "the current tree is inside the budget" 0 "$(rc_of .)"

d=$(tree at-3500); words 3500 > "$d/skills/ship-run/SKILL.md"
check_rc "a 3,500-word SKILL.md passes" 0 "$(rc_of "$d")"

d=$(tree over-3500); words 3501 > "$d/skills/ship-run/SKILL.md"
check_rc "a 3,501-word SKILL.md fails" 1 "$(rc_of "$d")"
check "the overrun message names the file and the count" \
  "skills/ship-run/SKILL.md: 3501 words, over the 3500-word budget" "$(out_of "$d")"

# super-agent's own cap, 2200 (#1399; 2483 from #1395), lowered by each later slice that deletes its prose.
d=$(tree sa-at-cap); mkdir -p "$d/skills/super-agent"; words 2200 > "$d/skills/super-agent/SKILL.md"
check_rc "a 2,200-word super-agent SKILL.md passes" 0 "$(rc_of "$d")"
d=$(tree sa-over-cap); mkdir -p "$d/skills/super-agent"; words 2201 > "$d/skills/super-agent/SKILL.md"
check_rc "a 2,201-word super-agent SKILL.md fails" 1 "$(rc_of "$d")"
check "its overrun message names its own budget" \
  "skills/super-agent/SKILL.md: 2201 words, over the 2200-word budget" "$(out_of "$d")"

# Lines are no longer the measure: a long file inside the word budget passes,
# which is what keeps a skill from dodging the budget with long lines instead.
d=$(tree many-lines); body 1000 > "$d/skills/ship-run/SKILL.md"
check_rc "a 1,000-line SKILL.md inside the word budget passes" 0 "$(rc_of "$d")"

# The count is `wc -w`'s, so every whitespace byte it splits on separates words:
# a vertical tab, a form feed or a carriage return between two words is not one
# word, which awk's default split on blanks alone would read it as.
d=$(tree odd-space)
{ i=0; while [ "$i" -lt 584 ]; do printf 'w\vw\fw\rw w\tw\n'; i=$((i + 1)); done; } > "$d/skills/ship-run/SKILL.md"
check "words split by a vertical tab, form feed or carriage return still count" \
  "skills/ship-run/SKILL.md: 3504 words, over the 3500-word budget" "$(out_of "$d")"

# Every owned skill is held, not ship alone.
d=$(tree other-skill); mkdir -p "$d/skills/other"; words 3501 > "$d/skills/other/SKILL.md"
check "another skill's overrun is reported" \
  "skills/other/SKILL.md: 3501 words, over the 3500-word budget" "$(out_of "$d")"

# Ship's always-read set: SKILL.md plus every reference file but the ones read
# only on their branch, summed against one budget.
d=$(tree sum-at-budget); words 3000 > "$d/skills/ship-run/SKILL.md"; words 11000 > "$d/skills/ship-run/reference/a.md"
check_rc "an always-read set of 14,000 words passes" 0 "$(rc_of "$d")"

d=$(tree sum-over-budget); words 3000 > "$d/skills/ship-run/SKILL.md"; words 11001 > "$d/skills/ship-run/reference/a.md"
check_rc "an always-read set of 14,001 words fails" 1 "$(rc_of "$d")"
check "the sum overrun names the set and the count" \
  "skills/ship-run: the always-read set is 14001 words, over the 14000-word budget" "$(out_of "$d")"

# A branch-only file is outside the sum, and a reference file the list does not
# name is inside it, so a new file counts until it is declared branch-only.
d=$(tree sum-branch-only); words 3000 > "$d/skills/ship-run/SKILL.md"; words 11000 > "$d/skills/ship-run/reference/a.md"
for f in rework small-lane unattended review-loop-examples merge-gate-branches review-unconverged spec-gaps tracker-targets pr-body-collapse; do
  words 1000 > "$d/skills/ship-run/reference/$f.md"
done
check_rc "the branch-only files stay outside the sum" 0 "$(rc_of "$d")"
words 1 > "$d/skills/ship-run/reference/new.md"
check "a reference file the branch-only list does not name counts" \
  "skills/ship-run: the always-read set is 14001 words, over the 14000-word budget" "$(out_of "$d")"

d=$(tree at-100); body 100 > "$d/skills/ship-run/reference/r.md"
check_rc "a 100-line reference with no ## Contents passes" 0 "$(rc_of "$d")"

d=$(tree over-100); body 101 > "$d/skills/ship-run/reference/r.md"
check_rc "a 101-line reference with no ## Contents fails" 1 "$(rc_of "$d")"
check "the reference message names the file and the count" \
  'skills/ship-run/reference/r.md: 101 lines and no `## Contents` heading in its first 15 lines' \
  "$(out_of "$d")"

d=$(tree over-100-listed); { printf '# R\n\n## Contents\n\n'; body 97; } > "$d/skills/ship-run/reference/r.md"
check_rc "a 101-line reference with ## Contents passes" 0 "$(rc_of "$d")"

# Field-versus-line anchoring: the list has to be at the top, where a reader
# lands. A file whose ## Contents sits below the fold reads as navigable to a
# grep of the whole file and is not.
d=$(tree contents-late); { body 15; printf '## Contents\n'; body 90; } > "$d/skills/ship-run/reference/r.md"
check_rc "## Contents on line 16 is too late" 1 "$(rc_of "$d")"

# Heading anchor: `##` at the start of the line, and the line is the heading.
d=$(tree contents-not-heading)
{ printf -- '- see ## Contents below\n### Contents\n'; body 99; } > "$d/skills/ship-run/reference/r.md"
check_rc "a mention of ## Contents is not the heading" 1 "$(rc_of "$d")"

# The fence trap: a fenced example carrying a `## Contents` line is example
# text, so a file whose only one sits inside a fence still has no heading.
d=$(tree contents-fenced)
{ printf -- '# R\n\n```markdown\n## Contents\n```\n'; body 96; } > "$d/skills/ship-run/reference/r.md"
check_rc "## Contents inside a fence is not the heading" 1 "$(rc_of "$d")"

# The three fence forms beyond a bare ```: a tilde fence, a fence opened under
# up to three spaces, and a longer run. Each hides its `## Contents` the same
# way, so a scan that only toggles on a column-0 ``` passes all three wrongly.
d=$(tree contents-fenced-tilde)
{ printf -- '# R\n\n~~~markdown\n## Contents\n~~~\n'; body 96; } > "$d/skills/ship-run/reference/r.md"
check_rc "## Contents inside a tilde fence is not the heading" 1 "$(rc_of "$d")"

d=$(tree contents-fenced-indented)
{ printf -- '# R\n\n   ```\n## Contents\n   ```\n'; body 96; } > "$d/skills/ship-run/reference/r.md"
check_rc "## Contents inside an indented fence is not the heading" 1 "$(rc_of "$d")"

d=$(tree contents-fenced-long)
{ printf -- '# R\n\n````\n```\n## Contents\n````\n'; body 95; } > "$d/skills/ship-run/reference/r.md"
check_rc "a shorter run does not close a longer fence" 1 "$(rc_of "$d")"

# The other side of the grammar: a fence has to close, so a heading after the
# closing line is a heading. A scan that never leaves the fenced state loses it.
d=$(tree contents-after-fence)
{ printf -- '# R\n\n~~~\nx\n~~~\n\n## Contents\n'; body 95; } > "$d/skills/ship-run/reference/r.md"
check_rc "a heading after a closed tilde fence is the heading" 0 "$(rc_of "$d")"

# The one asymmetry in the grammar: a backtick run carrying another backtick
# after it is an info string CommonMark disallows, so the line opens no fence
# and the heading under it is a heading. A scan that opens one here loses it.
d=$(tree contents-backtick-info)
{ printf -- '# R\n\n```foo`bar\n\n## Contents\n'; body 96; } > "$d/skills/ship-run/reference/r.md"
check_rc "a backtick info string opens no fence" 0 "$(rc_of "$d")"

# The list under `## Contents` is a map, and a map that does not match the file
# sends a reader to a heading that is not there. Both directions fail: a heading
# nobody listed, and an entry naming a heading that was renamed away.
d=$(tree heading-unlisted)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n\n## A\n\n## B\n'; body 94; } > "$d/skills/ship-run/reference/r.md"
check_rc "a heading with no entry fails" 1 "$(rc_of "$d")"
check "the message names the heading" \
  'skills/ship-run/reference/r.md: `## B` has no entry under `## Contents`' "$(out_of "$d")"

d=$(tree entry-stale)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n- [C](#c)\n\n## A\n'; body 94; } > "$d/skills/ship-run/reference/r.md"
check_rc "an entry naming no heading fails" 1 "$(rc_of "$d")"
check "the message names the entry" \
  'skills/ship-run/reference/r.md: `## Contents` entry `C` names no heading' "$(out_of "$d")"

d=$(tree contents-listed)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n- [B](#b)\n\nProse.\n\n## A\n\n## B\n'; body 92; } > "$d/skills/ship-run/reference/r.md"
check_rc "a list that matches the headings passes" 0 "$(rc_of "$d")"

# The list is the run of items directly under the heading. A bullet in the prose
# below it is prose, so a file can keep a bullet list of its levers without a
# heading for each.
d=$(tree prose-bullets)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n\nProse.\n\n- a lever\n- another\n\n## A\n'; body 91; } > "$d/skills/ship-run/reference/r.md"
check_rc "bullets below the list are not entries" 0 "$(rc_of "$d")"

# Whitespace around a heading or a link label is invisible in the rendered file,
# so a list that matches what a reader sees matches here too: both sides are
# trimmed, at both ends.
d=$(tree heading-trailing-space)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n\n## A \n'; body 94; } > "$d/skills/ship-run/reference/r.md"
check_rc "a trailing space on a heading is not a mismatch" 0 "$(rc_of "$d")"

d=$(tree padded)
{ printf '# R\n\n## Contents\n\n- [ A ](#a)\n\n##   A\n'; body 94; } > "$d/skills/ship-run/reference/r.md"
check_rc "padding inside the heading and the link label is not a mismatch" 0 "$(rc_of "$d")"

# The fence trap again, on both sides: a `## ` inside a fence is an example, so
# it needs no entry, and an entry for it would name no heading.
d=$(tree heading-fenced)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n\n## A\n\n```\n## Not a heading\n```\n\n~~~\n## Nor this\n~~~\n'; body 86; } > "$d/skills/ship-run/reference/r.md"
check_rc "a heading inside a fence needs no entry" 0 "$(rc_of "$d")"

# A fence opener is a non-list line like any other, so it ends the list: a bullet
# under a fenced example further down the section is prose, not a late entry.
d=$(tree list-then-fence)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n\n```\nx\n```\n\n- a lever\n\n## A\n'; body 89; } \
  > "$d/skills/ship-run/reference/r.md"
check_rc "a bullet after a fence in the section is not an entry" 0 "$(rc_of "$d")"

# CRLF: the marker is read the way the headings and the entries are, trimmed, so
# a file written on Windows is judged on its list rather than on its line endings.
d=$(tree crlf)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n\n## A\n'; body 94; } | sed 's/$/\r/' \
  > "$d/skills/ship-run/reference/r.md"
check_rc "a CRLF file is judged on its list" 0 "$(rc_of "$d")"

# An entry is a link only where the link syntax is there. `- [A] note` is whole
# text, so it names no heading and says so, rather than passing as `A`.
d=$(tree entry-not-a-link)
{ printf '# R\n\n## Contents\n\n- [A] note\n\n## A\n'; body 94; } > "$d/skills/ship-run/reference/r.md"
check_rc "a bracketed non-link entry is compared whole" 1 "$(rc_of "$d")"
check "the message quotes the whole entry" \
  'skills/ship-run/reference/r.md: `## A` has no entry under `## Contents`
skills/ship-run/reference/r.md: `## Contents` entry `[A] note` names no heading' "$(out_of "$d")"

# Four spaces make an indented code block, not a list item, so an example list
# inside the section cannot stand in for the map. A deeper item under a real
# entry is not the map either, and it does not end it: the entries after it are
# still entries.
d=$(tree indented-example)
{ printf '# R\n\n## Contents\n\n    - [A](#a)\n    - [B](#b)\n\n## A\n\n## B\n'; body 91; } \
  > "$d/skills/ship-run/reference/r.md"
check_rc "an indented code block is not the list" 1 "$(rc_of "$d")"

d=$(tree nested-entry)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n    - [A1](#a1)\n- [B](#b)\n\n## A\n\n## B\n'; body 90; } \
  > "$d/skills/ship-run/reference/r.md"
check_rc "a deeper item neither counts nor ends the list" 0 "$(rc_of "$d")"

# A heading under one to three spaces is an ATX heading, the same indent the
# fence grammar honours, so it is read as one on both sides: it can be listed,
# and it has to be.
d=$(tree heading-indented)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n- [Intro](#intro)\n\n  ## Intro\n\n## A\n'; body 95; } \
  > "$d/skills/ship-run/reference/r.md"
check_rc "an indented heading can be listed" 0 "$(rc_of "$d")"

d=$(tree heading-indented-unlisted)
{ printf '# R\n\n## Contents\n\n- [A](#a)\n\n## A\n\n  ## Sneaky\n'; body 95; } \
  > "$d/skills/ship-run/reference/r.md"
check_rc "an indented heading still needs an entry" 1 "$(rc_of "$d")"
check "the message names the indented heading" \
  'skills/ship-run/reference/r.md: `## Sneaky` has no entry under `## Contents`' "$(out_of "$d")"

# An entry that wraps is one entry: the continuation joins it, so it compares as
# the text a reader sees, and the entries below the wrap are still entries.
d=$(tree entry-wrapped)
{ printf '# R\n\n## Contents\n\n- [A long one that\n  wraps](#a-long-one-that-wraps)\n- [B](#b)\n\n## A long one that wraps\n\n## B\n'; body 92; } \
  > "$d/skills/ship-run/reference/r.md"
check_rc "a wrapped entry is one entry" 0 "$(rc_of "$d")"

# The delimiter inside the field: a label carrying a close bracket is still a
# link, so the label is taken from the last `](` rather than the first `]`.
d=$(tree label-bracket)
{ printf '# R\n\n## Contents\n\n- [A [x] B](#a-x-b)\n\n## A [x] B\n'; body 94; } \
  > "$d/skills/ship-run/reference/r.md"
check_rc "a bracket inside the label does not break the link" 0 "$(rc_of "$d")"

# Both budgets in one tree: the run reports every overrun, never the first.
d=$(tree both); words 3501 > "$d/skills/ship-run/SKILL.md"; body 101 > "$d/skills/ship-run/reference/r.md"
check "both overruns are reported" \
  "skills/ship-run/SKILL.md: 3501 words, over the 3500-word budget
skills/ship-run/reference/r.md: 101 lines and no \`## Contents\` heading in its first 15 lines" \
  "$(out_of "$d")"

# The empty glob: a skill with no reference directory is not an overrun.
d=$(tree no-reference); rmdir "$d/skills/ship-run/reference"
check_rc "a skill with no reference directory passes" 0 "$(rc_of "$d")"

# The profile's `## Local gate` section has a size budget of its own, in bytes:
# it once carried a catalogue of every test in one 6 KB line, and a profile is
# read at the start of every run. The section runs from its heading to the next
# `## ` heading, and a profile without the section, or a tree without a profile,
# has nothing to hold.
# <n>: a profile whose `## Local gate` section is exactly n bytes, the heading
# line and the blank line after it included, followed by another section.
gate_profile() {
  local d=$1 n=$2 pad
  mkdir -p "$d/docs/agents"
  pad=$((n - $(printf '## Local gate\n\n\n' | wc -c)))
  { printf '# Ship profile\n\n## Host\n\nHost: github\n\n## Local gate\n\n'
    head -c "$pad" /dev/zero | tr '\0' 'x'; printf '\n## CI\n\nLegs: none\n'; } > "$d/docs/agents/ship.md"
}

d=$(tree gate-at-budget); gate_profile "$d" 11000
check_rc "a Local gate section of 11000 bytes passes" 0 "$(rc_of "$d")"

d=$(tree gate-over-budget); gate_profile "$d" 11001
check_rc "a Local gate section of 11001 bytes fails" 1 "$(rc_of "$d")"
check "the message names the file, the section and the count" \
  'docs/agents/ship.md: `## Local gate` is 11001 bytes, over the 11000-byte budget' "$(out_of "$d")"

# A long neighbour is not the section: the count stops at the next heading.
d=$(tree gate-neighbour-long); gate_profile "$d" 100; head -c 20000 /dev/zero | tr '\0' 'y' >> "$d/docs/agents/ship.md"
check_rc "a long section after the Local gate does not count against it" 0 "$(rc_of "$d")"

d=$(tree gate-absent); mkdir -p "$d/docs/agents"; printf '# Ship profile\n\n## Host\n\nHost: github\n' > "$d/docs/agents/ship.md"
check_rc "a profile without a Local gate section passes" 0 "$(rc_of "$d")"

# The tooling path: a root that is not there answers 2, not a vacuous 0 on a
# tree whose files no glob matched.
check_rc "a root that does not exist is tooling" 2 "$(rc_of "$fixture/absent")"

# The other tooling path: a file the glob matched and awk could not read. Root
# reads it anyway, so the case only runs where the mode bits bind.
if [ "$(id -u)" != 0 ]; then
  d=$(tree unreadable); chmod 000 "$d/skills/ship-run/SKILL.md"
  check_rc "a file that cannot be read is tooling" 2 "$(rc_of "$d")"
  chmod 644 "$d/skills/ship-run/SKILL.md"

  # The same on the reference side, where the answer would otherwise be a
  # missing-Contents violation: the line count is taken first, so a file awk
  # cannot open stops the run at 2 before the heading scan ever reads it.
  d=$(tree unreadable-reference)
  body 101 > "$d/skills/ship-run/reference/r.md"; chmod 000 "$d/skills/ship-run/reference/r.md"
  check_rc "a reference file that cannot be read is tooling" 2 "$(rc_of "$d")"
  chmod 644 "$d/skills/ship-run/reference/r.md"

  # The profile's byte budget reads the file with awk too, and an unreadable one
  # must not read as a section of zero bytes.
  d=$(tree unreadable-profile); gate_profile "$d" 100; chmod 000 "$d/docs/agents/ship.md"
  check_rc "a profile that cannot be read is tooling" 2 "$(rc_of "$d")"
  chmod 644 "$d/docs/agents/ship.md"
else
  skipped "a file that cannot be read is tooling"
  skipped "a reference file that cannot be read is tooling"
  skipped "a profile that cannot be read is tooling"
fi

finish
