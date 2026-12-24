#!/usr/bin/env bash
# skills/ship-run/scripts/run-file.sh `note`: one line appended under a `## ` section
# of the Run file, the section created at the end when the record has none, so a
# run writes its Round, Stop and evidence lines through a mechanic instead of a
# heredoc edit the worktree guard refuses (#787). The seam is
# `run-file note <section> <line> --file <run file>`: an exit code, one JSON
# answer, and the Run file's bytes.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
m=$PWD/skills/ship-run/scripts/run-file.sh
rf=$(bash "$m" init 9 --scratchpad "$T/sp" | jq -r .run_file)

# note <args>...: sets out and status for one call.
note() { out=$(bash "$m" note "$@" 2>/dev/null); status=$?; }
section() { awk -v h="## $1" '/^## /{ f = ($0 == h) } f' "$rf"; }

# A section the record already has: the line lands after its last line and
# before the next heading.
printf '\n## Evidence\n\nProbe: a: true => exit 0 at abc1234: ok\n\n## Zeta\n' >> "$rf"
note Evidence 'Round: self-review 1: clean' --file "$rf"
check_rc "a line under an existing section is accepted" 0 "$status"
check "the answer names the section and the line" '{"run_file":"'"$rf"'","section":"Evidence","line":"Round: self-review 1: clean"}' "$(jq -c . <<<"$out")"
check "the line follows the section's last line" $'Probe: a: true => exit 0 at abc1234: ok\nRound: self-review 1: clean' "$(section Evidence | grep -v '^$' | tail -n 2)"
note Evidence 'Stop: self-review: tree unchanged' --issue 9 --scratchpad "$T/sp"
check_rc "the --issue form finds the same record" 0 "$status"
check "a second line follows the first" $'Round: self-review 1: clean\nStop: self-review: tree unchanged' "$(section Evidence | grep -v '^$' | tail -n 2)"
check "the next section is untouched" "## Zeta" "$(tail -n 1 "$rf")"

# A section the record lacks is created at the end.
note 'Ship notes' 'Round: self-review: report at scratch/standards/standards-report.md' --file "$rf"
check_rc "a missing section is created" 0 "$status"
check "the heading and the line close the file" $'## Ship notes\n\nRound: self-review: report at scratch/standards/standards-report.md' "$(tail -n 3 "$rf")"

# Malformed calls are the usage error, and the record stays as it was.
before=$(cat "$rf")
for args in "" "Evidence" "Evidence ''" "'' x" "Evidence -x" "-x y" "'## Evidence' y" "Evidence '## heading'"; do
  eval "note $args --file \"\$rf\""
  check_rc "note $args is tooling" 2 "$status"
done
note Evidence $'two\nlines' --file "$rf"
check_rc "a two-line note is tooling" 2 "$status"
check "no malformed call touched the record" "$before" "$(cat "$rf")"

# A Criterion line is written only in the form `gate clean` reads (#853), so the
# gate never holds on a met line's form; the refusal names both forms.
forms="a Criterion line is \`Criterion <n>: met: <proof>\` or \`Criterion <n>: not met: <reason>\`, the form gate clean reads:"
for line in 'Criterion 2: met at 907b1bf: test green' 'Criterion 2: met:' $'Criterion 2: met: \t' 'Criterion 2: not met:' 'Criterion 2: done' 'Criterion two: met: x' 'Criterion 2 met: x'; do
  note Evidence "$line" --file "$rf"
  check_rc "$line is refused" 1 "$status"
  check "the refusal of $line names the accepted forms" "$forms $line" "$(jq -r .error <<<"$out")"
done
check "no refused Criterion line touched the record" "$before" "$(cat "$rf")"
for line in 'Criterion 2: met: tests/run-file-note.test.sh green at 907b1bf' 'Criterion 3: not met: the host action needs a human'; do
  note Evidence "$line" --file "$rf"
  check_rc "$line is accepted" 0 "$status"
  check "$line is written unchanged" "$line" "$(section Evidence | grep -v '^$' | tail -n 1)"
done

# A line under `## Criteria` is an entry the gate holds: note numbers it after
# the highest entry, so a phase-1 rewrite's replacement is owed its own line
# (#863). A Criterion line there stays an attestation, written unchanged.
crf=$(printf '%s\n' '- [ ] a' '- [ ] b' | bash "$m" init 10 --scratchpad "$T/sp" --criteria - | jq -r .run_file)
rf=$crf
note Criteria 'the replacement criterion' --file "$crf"
check_rc "a Criteria line is accepted" 0 "$status"
check "the line is the next numbered entry" '- 3: the replacement criterion' "$(jq -r .line <<<"$out")"
note Criteria 'Criterion 3: met: tests/run-file-note.test.sh green' --file "$crf"
note Criteria 'another' --file "$crf"
check "a Criterion line stays unchanged and the next entry is 4" \
  $'- 1: a\n- 2: b\n- 3: the replacement criterion\nAdded: 3\nCriterion 3: met: tests/run-file-note.test.sh green\n- 4: another\nAdded: 4' \
  "$(section Criteria | grep -v -e '^$' -e '^## ')"
# Only `Criterion <n>: ` opens an attestation there: other text on that word is
# criterion text, and an attestation out of the gate's form is still refused.
note Criteria 'Criterion parser keeps the replacement text' --file "$crf"
check "criterion text opening on Criterion is numbered" '- 5: Criterion parser keeps the replacement text' "$(jq -r .line <<<"$out")"
note Criteria 'Criterion 3: met at 907b1bf: test green' --file "$crf"
check_rc "an off-form attestation under Criteria is refused" 1 "$status"
rf=$(bash "$m" init 11 --scratchpad "$T/sp" | jq -r .run_file)
note Criteria 'first of its kind' --file "$rf"
check "a record with no Criteria section starts at 1" $'- 1: first of its kind\nAdded: 1' "$(section Criteria | grep -v -e '^$' -e '^## ')"

# Several `<section> <line>` pairs are one write: each lands in its own section,
# in the order given, and one invalid pair leaves the record byte for byte.
rf=$(printf '%s\n' '- [ ] a' | bash "$m" init 12 --scratchpad "$T/sp" --criteria - | jq -r .run_file)
note Evidence 'Round: codex 1: 1 fixed; no change' 'Ship notes' 'Ship-note: b' Evidence 'Stop: codex: cap' --file "$rf"
check_rc "three notes in one call are accepted" 0 "$status"
check "the answer lists every note in order" \
  '[["Evidence","Round: codex 1: 1 fixed; no change"],["Ship notes","Ship-note: b"],["Evidence","Stop: codex: cap"]]' \
  "$(jq -c '[.notes[] | [.section, .line]]' <<<"$out")"
check "the answer names the record, not the working copy" "$rf" "$(jq -r .run_file <<<"$out")"
check "both Evidence lines land in order" $'Round: codex 1: 1 fixed; no change\nStop: codex: cap' "$(section Evidence | grep -v -e '^$' -e '^## ')"
check "the other section takes its own line" 'Ship-note: b' "$(section 'Ship notes' | grep -v -e '^$' -e '^## ')"
note Criteria 'second' Criteria 'third' Evidence 'Criterion 3: met: a test' --issue 12 --scratchpad "$T/sp"
check "criteria noted together are numbered in turn" $'- 1: a\n- 2: second\nAdded: 2\n- 3: third\nAdded: 3' "$(section Criteria | grep -v -e '^$' -e '^## ')"

before=$(cat "$rf"; echo x)
# refused <want rc> <what> <pair>...: the call fails and the record is unchanged.
refused() {
  local want=$1 what=$2; shift 2
  note "$@" --file "$rf"
  check_rc "$what is refused" "$want" "$status"
  check "$what writes nothing" "$before" "$(cat "$rf"; echo x)"
}
refused 1 "an off-form Criterion last" Evidence 'fine' Criteria 'fourth' Evidence 'Criterion 1: done'
error=$(jq -r .error <<<"$out")
check "the refusal names the invalid line" yes "$(grep -q 'Criterion 1: done$' <<<"$error" && echo yes || echo no)"
refused 1 "an off-form Criterion first" Evidence 'Criterion 1: done' Evidence 'fine'
refused 1 "a hand-written Suite line in the middle" Evidence 'fine' Verification 'Suite: e2e: pass at abc1234' Evidence 'also fine'
refused 1 "a Past-cap line whose Report file is missing" Evidence 'fine' Evidence "Past-cap: codex: tree unchanged at abc1234: local review $T/none.md: clean"
refused 2 "a pair with no line" Evidence 'fine' Evidence
refused 2 "an empty line among valid ones" Evidence 'fine' Evidence ''
refused 2 "a line opening on a dash" Evidence 'fine' Evidence '- x'
refused 2 "a two-line note among valid ones" Evidence $'two\nlines' Evidence 'fine'
refused 2 "a heading as section" Evidence 'fine' '## Evidence' 'x'
refused 2 "a pair after the flags" Evidence 'fine' --scratchpad "$T/sp" Evidence 'late'
# Another call's write landing while the pairs are checked is kept, not renamed over.
mkdir -p "$T/bin"
printf '#!/bin/sh\n[ -e "%s/hit" ] || { : > "%s/hit"; echo "Ship-note: concurrent" >> "%s"; }\nexec "%s" "$@"\n' \
  "$T" "$T" "$rf" "$(command -v jq)" > "$T/bin/jq"
chmod +x "$T/bin/jq"
out=$(PATH=$T/bin:$PATH bash "$m" note Evidence 'mine' --file "$rf" 2>/dev/null); status=$?
check_rc "a record changed meanwhile refuses the note" 1 "$status"
check "and keeps the other call's line, not this one" 'Ship-note: concurrent' "$(tail -n 1 "$rf")"
check "no working copy is left beside the record" run.md "$(ls "$(dirname "$rf")")"

# A section ship-run does not know is refused (#1733): a near miss would exit 0
# and drop the line from the merge summary.
known=('Deviations log' Evidence Criteria 'Verification results' Verification 'Direct calls' Subagents Audit 'Local gate' 'Merge admission' Grade 'Design and plan' 'Audit gate' 'Ship notes')
accepted=$(IFS=,; printf '%s' "${known[*]}")
accepted=${accepted//,/, }
printf '\n## Deviations\n\nalready here\n' >> "$rf"
before=$(cat "$rf"; echo x)
for sect in Deviations 'deviations log' Criteria-dummy evidence ' Evidence' 'Review notes'; do
  note "$sect" 'a line' --file "$rf"
  check_rc "note '$sect' is refused" 1 "$status"
  check "the refusal of '$sect' names it and the accepted sections" "unknown section \`$sect\`, nothing written: a section is one of $accepted" "$(jq -r .error <<<"$out")"
done
note Deviations 'Stop: self-review: tree unchanged' --file "$rf"
check_rc "a tagged line under an unknown section is refused" 1 "$status"
note Evidence 'fine' Deviations 'x' --file "$rf"
check_rc "a known section then an unknown one is refused" 1 "$status"
note Deviations 'x' Evidence 'fine' --file "$rf"
check_rc "an unknown section then a known one is refused" 1 "$status"
check "no unknown section touched the record" "$before" "$(cat "$rf"; echo x)"

# Every known name is accepted, in a record that lacks the section and in one
# that has it; trailing whitespace names the same section.
for sect in "${known[@]}"; do
  one=$T/one.md
  printf '# ship run\n' > "$one"
  note "$sect" 'first' --file "$one"
  check_rc "note '$sect' creates the section" 0 "$status"
  note "$sect " 'second' --file "$one"
  check_rc "note '$sect' with a trailing space appends to it" 0 "$status"
  check "'$sect' has one heading" 1 "$(grep -c '^## ' "$one")"
  check "'$sect' holds both lines" 2 "$(grep -cE 'first$|second$' "$one")"
  check "'$sect' answers without the trailing space" "$sect" "$(jq -r .section <<<"$out")"
done

help=$(bash "$m" --help | sed 's/^# *//' | tr '\n' ' ' | tr -s ' ')
for sect in "${known[@]}"; do
  check "--help lists $sect" yes "$(grep -qF "\`$sect\`" <<<"$help" && echo yes || echo no)"
done
check "--help says any other name is refused" yes "$(grep -qF 'note refuses any other' <<<"$help" && echo yes || echo no)"
check "--help documents the verb and both its answers" "2" "$(bash "$m" --help | grep -c -e 'note <section> <line> \[<section> <line>\]' -e 'note: {run_file, section, line}, or {run_file, notes\[\]}')"
finish
