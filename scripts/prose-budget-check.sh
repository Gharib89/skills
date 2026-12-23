#!/usr/bin/env bash
# The prose budget on the skills' own documents. A run reads SKILL.md top to bottom
# at load, so a file that outgrows its budget buries the pipeline behind its own
# reference material, and a reference file long enough to scroll needs a map at
# the top rather than at the point a reader gives up. The thresholds and the
# paths, whole: `skills/*/SKILL.md` at most 3500 words (super-agent's 2197), ship's always-read set at
# most 13951 words in sum, and every `skills/*/reference/*.md` over 100 lines
# opening with a `## Contents` heading inside its first 15 lines whose list
# matches the file's `## ` headings.
# `scripts/check.sh full` runs this as its `prose-budget` row, which
# scripts/local-gate.sh reports under the same name, in every lane.
# The SKILL.md budget counts words, split on whitespace as `wc -w` splits them,
# because a line budget let long lines through: setup-skills carried 4,631 words
# in 184 lines under the old 350-line cap. 3500 is ship's SKILL.md at 3,330 words
# (#606), rounded up to the next 500: a ratchet, so prose that regrows fails here
# instead of accumulating again. super-agent's SKILL.md has a cap of its own, 3000
# at #1385, 2621 after #1388 moved the task rules to reference/tasks.md, 2521
# after #1389 moved the escalation holds to reference/wake-actions.md, 2513 after #1391
# moved the routing rules to reference/routing.md, 2496 after #1393 moved the wake
# facts and the schedule check to reference pages, 2495 after #1390 moved the
# watcher's timeout reason to reference/watching.md, 2487 after #1396 trimmed the
# backstop and stale-copy lines, 2483 after #1395 replaced the 100k compaction line and the
# daily handover section, 2200 after #1399 made the loop the wake command, 2197 after
# #1397 moved the first-wake branch check to reference/step-ins.md: every call
# of the pinned thread reads it, and each later slice that deletes its prose lowers
# the cap to its after-count, never raising it.
#
# Ship's always-read set has a word budget of its own, 13951: `skills/ship-run/SKILL.md`
# plus every `skills/ship-run/reference/*.md` but the files a run reads only on their
# branch (the case list below). A full-lane run reads that whole set, so a rule
# moved out of SKILL.md into a reference file still costs every run; the per-file
# caps never bounded the sum. 16000 was the set after prose restating what a
# script already refuses became a pointer at that refusal (#1256); 14000 was the
# set at 13,871 words after #1489 cut the rest of those restatements and kept one
# copy of each rule stated twice, rounded up to the next 500, the same ratchet.
# #1660 lowered it from 14000 to 13998 and #1719 to 13951, each the set as
# measured after that change, not rounded, so a word added to the set needs a
# word cut from it. A reference file the list does not name counts, so a new
# file is in the sum until it is declared branch-only here.
#
# The ship profile's `## Local gate` section, `docs/agents/ship.md`, has a byte
# budget of its own, 11000: every run reads the profile at its start, and the
# section once carried a catalogue of every test in one 6 KB line. 11000 is the
# section after that catalogue became one line per test kind, rounded up to the
# next 500. The section runs from its heading to the next `## ` line, counted
# without the fence grammar below, which the profile's section has no use for.
#
#   scripts/prose-budget-check.sh [<root>]
#
# stdout: one line per violation, nothing when every file is inside the budget
# exit: 0 inside the budget · 1 over it · 2 tooling
set -uo pipefail
root=${1:-.}
[ -d "$root" ] || { printf 'not a directory: %s\n' "$root" >&2; exit 2; }
shopt -s nullglob

# awk reports an unreadable file in its exit status, and an ignored status turns
# that into a count of nothing and a budget answer about a file nobody read.
lines() { awk 'END{print NR}' "$1"; }
# `wc -w` itself, since awk's default split sees blanks alone and a vertical tab,
# form feed or carriage return would join two words; `$((n))` drops the padding
# a BSD `wc` prints.
words() { local n; n=$(wc -w < "$1") || return; printf '%s\n' "$((n))"; }

# One awk over the whole file rather than `head | grep`, because this script runs
# under pipefail: a SIGPIPE on the head of that pipeline would read as a file
# without the heading. It answers both halves of the budget's `## Contents` rule,
# so the fence grammar below is stated once.
#
# A `## Contents` line inside a fenced example is example text, so the scan
# tracks fences, in the grammar `SHIP_AWK_FENCE` in skills/ship-run/scripts/_lib.sh
# states in full: three or more backticks or tildes under up to three spaces
# open a fence, and only a bare run of the same character at least as long
# closes it, with one asymmetry: a backtick run carrying another backtick after
# it is an info string CommonMark disallows, so the line is paragraph text and
# opens nothing. This is a second copy of that grammar because a local gate never
# sources `_lib.sh`, which serves ship's mechanics alone; the tilde, long-run
# and indented cases in tests/prose-budget.test.sh are what hold the copy to it.
#
# The second half is the list itself: a map that does not match the file sends a
# reader to a heading that is not there, which is worse than no map, so every
# `## ` heading has an entry and every entry names a heading. The list is the run
# of list items directly under the heading, blank lines included and the first
# other line, a fence delimiter among them, ending it, so a bullet in the prose
# below is prose. An item is one at the same up-to-three-space indent the fence
# grammar allows: four spaces open an indented code block, so an example list in
# the section is not the map, and a deeper item is a sub-list, which is neither an
# entry nor the end of the list. An entry that wraps onto indented continuation
# lines is one entry, joined with a space, because it is one entry to the reader
# comparing the list against the file; the label is taken from the last `](` on
# it, so a close bracket inside the label does not end it early. An entry names a heading when its bracketed link text, or its
# whole text where the `](` is not there to make it a link, equals the heading;
# both sides are trimmed at both ends, so padding and a CRLF line ending, neither
# of them visible in the file a reader compares the list against, are neither.
# Headings, entries and fences alike are read off the de-indented copy `s`, so
# the up-to-three-space indent CommonMark allows is one rule here too.
#
#   contents_check <file> <display-name> <line-count>
#
# stdout: one line per violation · exit: 0 clean · 1 a `## Contents` violation
contents_check() {
  awk -v name="$2" -v count="$3" '
    function record(   t, p, q) {
      if (pending == "") return
      t = pending; sub(/[ \t\r]+$/, "", t)
      if (substr(t, 1, 1) == "[") {
        p = 0
        while ((q = index(substr(t, p + 1), "](")) > 0) p += q
        if (p > 1) {
          t = substr(t, 2, p - 2); sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
        }
      }
      ents[t] = 1; eorder[++ne] = t
      pending = ""
    }
    {
      s = $0; if (match(s, /^ +/)) s = substr(s, (RLENGTH < 3 ? RLENGTH : 3) + 1); c = substr(s, 1, 1)
      if (c == "`" || c == "~") {
        n = 0; while (substr(s, n + 1, 1) == c) n++
        if (n >= 3) {
          if (!fenced) {
            if (!(c == "`" && index(substr(s, n + 1), "`"))) {
              fenced = 1; fchar = c; flen = n
            }
          }
          else if (c == fchar && n >= flen && substr(s, n + 1) ~ /^[ \t\r]*$/) fenced = 0
          record(); listing = 0
          next
        }
      }
      if (fenced) next
      if (s ~ /^## /) {
        record()
        h = substr(s, 4); sub(/^[ \t]+/, "", h); sub(/[ \t\r]+$/, "", h)
        if (h == "Contents") { if (NR <= 15) anchored = 1; listing = 1; next }
        listing = 0; heads[h] = 1; horder[++nh] = h
        next
      }
      if (listing) {
        if ($0 ~ /^[ \t\r]*$/) { record(); next }
        if (s ~ /^([-*+]|[0-9]+\.)[ \t]+/) {
          record()
          pending = s; sub(/^([-*+]|[0-9]+\.)[ \t]+/, "", pending)
          next
        }
        if ($0 ~ /^[ \t]+([-*+]|[0-9]+\.)[ \t]+/) { record(); next }
        if (pending != "" && $0 ~ /^[ \t]+[^ \t]/) {
          cont = $0; sub(/^[ \t]+/, "", cont); sub(/[ \t\r]+$/, "", cont)
          pending = pending " " cont
          next
        }
        record(); listing = 0
      }
    }
    END{
      record()
      if (!anchored) {
        printf "%s: %s lines and no `## Contents` heading in its first 15 lines\n", name, count
        exit 1
      }
      for (i = 1; i <= nh; i++)
        if (!(horder[i] in ents)) {
          printf "%s: `## %s` has no entry under `## Contents`\n", name, horder[i]; bad = 1
        }
      for (i = 1; i <= ne; i++)
        if (!(eorder[i] in heads)) {
          printf "%s: `## Contents` entry `%s` names no heading\n", name, eorder[i]; bad = 1
        }
      exit bad
    }
  ' "$1"
}

rc=0
for f in "$root"/skills/*/SKILL.md; do
  n=$(words "$f") || { printf 'cannot read %s\n' "$f" >&2; exit 2; }
  cap=3500
  case $f in */skills/super-agent/SKILL.md) cap=2197 ;; esac
  [ "$n" -le "$cap" ] \
    || { printf '%s: %s words, over the %s-word budget\n' "${f#"$root"/}" "$n" "$cap"; rc=1; }
done
if [ -f "$root/skills/ship-run/SKILL.md" ]; then
  sum=0
  for f in "$root"/skills/ship-run/SKILL.md "$root"/skills/ship-run/reference/*.md; do
    case ${f##*/} in
      rework.md|resume.md|audit.md|small-lane.md|unattended.md|review-loop-examples.md|merge-gate-branches.md|review-unconverged.md|spec-gaps.md|tracker-targets.md|pr-body-collapse.md|runtime-map.md|screenshots.md) continue ;;
    esac
    n=$(words "$f") || { printf 'cannot read %s\n' "$f" >&2; exit 2; }
    sum=$((sum + n))
  done
  [ "$sum" -le 13951 ] \
    || { printf 'skills/ship-run: the always-read set is %s words, over the 13951-word budget\n' "$sum"; rc=1; }
fi
for f in "$root"/skills/*/reference/*.md; do
  n=$(lines "$f") || { printf 'cannot read %s\n' "$f" >&2; exit 2; }
  [ "$n" -gt 100 ] || continue
  contents_check "$f" "${f#"$root"/}" "$n"; crc=$?
  # A status the helper does not document is awk failing, which the header
  # promises as 2, the way the `lines` read above answers an unreadable file.
  case $crc in
    0) ;;
    1) rc=1 ;;
    *) printf 'cannot read %s\n' "$f" >&2; exit 2 ;;
  esac
done
profile=$root/docs/agents/ship.md
if [ -f "$profile" ]; then
  n=$(LC_ALL=C awk '/^## /{on = ($0 == "## Local gate")} on{n += length($0) + 1} END{print n + 0}' "$profile") \
    || { printf 'cannot read %s\n' "$profile" >&2; exit 2; }
  [ "$n" -le 11000 ] \
    || { printf '%s: `## Local gate` is %s bytes, over the 11000-byte budget\n' "${profile#"$root"/}" "$n"; rc=1; }
fi
exit $rc
