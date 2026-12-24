#!/usr/bin/env bash
# The run-file mechanic's two projections of the record (#1657): `tasks`, the ten
# checklist rows as the harness tasks they are displayed as, and `summary`, what
# the merge summary and the PR body restate from it. Both only read: the seam is
# an exit code, one JSON answer and an unchanged Run file.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT
m=$PWD/skills/ship-run/scripts/run-file.sh
run() { bash "$m" "$@" 2>/dev/null; }

# --- tasks ----------------------------------------------------------------------

init=$(run init 1 --scratchpad "$T" --tripwires 'lock (both files)' --verifications 'unit,e2e' --reviewers 'codex, claude' --legs build)
rf=$(jq -r .run_file <<<"$init")
t=$(run tasks --issue 1 --scratchpad "$T")
check "a fresh record's tasks are init's items, word for word" "$(jq -c .items <<<"$init")" "$(jq -c '[.tasks[].item]' <<<"$t")"
check "a fresh record has phase 0 running and the rest pending" \
  '["in_progress","pending","pending","pending","pending","pending","pending","pending","pending","pending"]' "$(jq -c '[.tasks[].mirror]' <<<"$t")"
check "only the open phase carries the reference to re-read" '[[0,"reference/isolate.md"]]' "$(jq -c '[.tasks[] | select(.read) | [.phase, .read]]' <<<"$t")"

# Every state a row can hold: closed with a range, re-opened, skipped, rebuilt.
rows=$(run init 2 --scratchpad "$T" --tripwires 'lock (both files)' --verifications 'unit,e2e' --reviewers 'codex, claude' --legs build \
  --state '0=done:10:00→10:05' --state '1=done' --state '2=done:23:50→00:10+1d' --state '3=open' --state '4=open' | jq -r .run_file)
# A checklist-shaped line below the checklist is a note, not a row.
run note 'Design and plan' 'see row 5 below' --file "$rows" >/dev/null
printf '%s\n' '- [x] 5 · copied (09:00→09:01)' >> "$rows"
before=$(cat "$rows")
t=$(run tasks --file "$rows")
check "states map to the task states" \
  '["completed","completed","completed","in_progress","in_progress","pending","pending","pending","pending","pending"]' "$(jq -c '[.tasks[].mirror]' <<<"$t")"
check "a stamped row's task keeps init's wording" "$(jq -c .items <<<"$init")" "$(jq -c '[.tasks[].item]' <<<"$t")"
check "both overlapping phases name their reference" '[3,4]' "$(jq -c '[.tasks[] | select(.read) | .phase]' <<<"$t")"
check "tasks writes nothing" "$before" "$(cat "$rows")"
sk=$(run init 3 --scratchpad "$T" --state '0=skipped:not needed (really)' | jq -r .run_file)
check "a skipped row is a completed task without its reason" \
  '["completed","0 · Isolate: preflight, read the issue, worktree (or in place) on a fresh branch off the default"]' \
  "$(run tasks --file "$sk" | jq -c '.tasks[0] | [.mirror, .item]')"

# The mirror a flip returns and the one tasks derives are one reading.
flip=$(run next 1 --file "$rf")
check "tasks agrees with the flip's own mirrors" "$(jq -c '[.closed.mirror, .opened.mirror]' <<<"$flip")" \
  "$(run tasks --file "$rf" | jq -c '[.tasks[0, 1].mirror]')"

printf 'overwritten\n' > "$T/bad.md"
bad=$(run tasks --file "$T/bad.md"); check_rc "an overwritten record is refused" 1 "$?"
error=$(jq -r .error <<<"$bad")
check "the refusal carries the rebuild" yes "$(grep -q -- '--rebuild' <<<"$error" && echo yes || echo no)"
run tasks >/dev/null; check_rc "tasks with no record named is tooling" 2 "$?"
run tasks --file "$rf" --head abcdef0 >/dev/null; check_rc "tasks takes no --head" 2 "$?"

# --- summary --------------------------------------------------------------------

empty=$(run summary --file "$rf")
check "an untouched record's summary is empty, never invented" \
  '{"grade":null,"lane":null,"deviations":[],"self_review":{"rounds":[],"stop":null},"evidence":[],"overrides":[],"local_gate":null,"filed":[],"noted":[],"ship_defects":[],"ship_notes":[],"direct_calls":[]}' \
  "$(jq -c '{grade, lane, deviations, self_review, evidence, overrides, local_gate, filed, noted, ship_defects, ship_notes, direct_calls}' <<<"$empty")"
check "a verification still pending says so" '["unit: pending","e2e: pending"]' "$(jq -c .verification <<<"$empty")"
check "each reviewer on the row is listed, with no stop yet" \
  '[{"name":"codex","rounds":[],"stop":null,"local_review":[]},{"name":"claude","rounds":[],"stop":null,"local_review":[]}]' "$(jq -c .reviewers <<<"$empty")"
check "the timing row is timing's own" "$(run timing --file "$rf" | jq -r .row)" "$(jq -r .timing <<<"$empty")"

echo report > "$T/local.md"
run grade minor --file "$rf" >/dev/null
run note 'Deviations log' 'took B over A' 'Deviations log' 'dropped C' \
  'Design and plan' 'Lane: inline' 'Design and plan' 'Lane: full' \
  Evidence 'Round: self-review 1: 2 fixed; 1 file changed' Evidence 'Stop: self-review: cap' \
  Evidence 'Round: self-review 2: none; no change' Evidence 'Stop: self-review: tree unchanged' \
  Evidence 'Round: codex 1: 1 fixed; 1 file changed' Evidence 'codex r1: missing guard: fixed in abc1234' \
  Evidence 'Stop: codex: cap at abcdef0' Evidence "Past-cap: codex: tree unchanged at abcdef0: local review $T/local.md: clean" \
  Evidence 'Stop: claude: not invoked: codex reviewed' Evidence 'Override: codex: a finding, its evidence' \
  Evidence 'Criterion 1: met: a test' Evidence 'Ran: unit at abcdef0' \
  'Design and plan' 'Filed: https://x/1: a find' 'Design and plan' 'Noted: a typo' 'Ship notes' 'Ship-note: odd prose' 'Ship notes' 'Ship-defect: gap' --file "$rf" >/dev/null
run call 'no mechanic' --file "$rf" -- gh api repos/o/r >/dev/null
printf '{"verdict":"pass","gates":{"secrets":"pass"}}' | run gate record - --head abcdef0 --file "$rf" >/dev/null
# A fenced line is an example, never evidence.
printf '\n```\nNoted: fenced\n```\n' >> "$rf"
before=$(cat "$rf")
s=$(run summary --file "$rf"); check_rc "summary exits ok" 0 "$?"
check "summary writes nothing" "$before" "$(cat "$rf")"
check "grade and the last lane line" '["minor","full"]' "$(jq -c '[.grade, .lane]' <<<"$s")"
check "the deviations log is verbatim, its placeholder gone" '["took B over A","dropped C"]' "$(jq -c .deviations <<<"$s")"
check "the self-review's rounds, and its last stop deciding" \
  '{"rounds":["1: 2 fixed; 1 file changed","2: none; no change"],"stop":"tree unchanged"}' "$(jq -c .self_review <<<"$s")"
check "each reviewer's rounds, stop and local review" \
  '[{"name":"codex","rounds":["1: 1 fixed; 1 file changed"],"stop":"cap at abcdef0","local_review":["Past-cap: tree unchanged at abcdef0: local review '"$T"'/local.md: clean"]},{"name":"claude","rounds":[],"stop":"not invoked: codex reviewed","local_review":[]}]' \
  "$(jq -c .reviewers <<<"$s")"
check "evidence is what no other field or mechanic carries" '["codex r1: missing guard: fixed in abc1234"]' "$(jq -c .evidence <<<"$s")"
check "overrides, finds, defects and notes by their tags" \
  '[["codex: a finding, its evidence"],["https://x/1: a find"],["a typo"],["gap"],["odd prose"]]' \
  "$(jq -c '[.overrides, .filed, .noted, .ship_defects, .ship_notes]' <<<"$s")"
check "direct calls, the placeholder gone" '["gh api repos/o/r · no mechanic"]' "$(jq -c .direct_calls <<<"$s")"
check "the last local gate record" '{"head":"abcdef0","verdict":"pass","gates":{"secrets":"pass"}}' "$(jq -c .local_gate <<<"$s")"

# A line no gate reads is shown as evidence, never dropped or read as a round.
run note Evidence 'Round: codex 0: all fixed' Evidence 'Round: other 1: 2 fixed; no change' Evidence 'Stop: other: cap at abcdef0' \
  Evidence 'Override: none' Verification 'smoke: pass' --file "$rf" >/dev/null
s=$(run summary --file "$rf")
check "an off-form round and an unlisted reviewer's lines stay visible" \
  '["codex r1: missing guard: fixed in abc1234","Round: codex 0: all fixed","Round: other 1: 2 fixed; no change","Stop: other: cap at abcdef0"]' "$(jq -c .evidence <<<"$s")"
check "and are no round of a listed one" '["1: 1 fixed; 1 file changed"]' "$(jq -c '.reviewers[0].rounds' <<<"$s")"
check "an override of none is none" '["codex: a finding, its evidence"]' "$(jq -c .overrides <<<"$s")"
check "a result noted under Verification follows the results" '["unit: pending","e2e: pending","smoke: pass"]' "$(jq -c .verification <<<"$s")"

run summary --file "$T/none.md" >/dev/null; check_rc "summary of a missing record is refused" 1 "$?"
run summary --file "$rf" --result unit=pass >/dev/null; check_rc "summary takes no --result" 2 "$?"
# Past what one argument may hold, jq never starts: an error, never an empty answer.
{ cat "$rf"; head -c 3000000 /dev/zero | tr '\0' x; echo; } > "$T/huge.md"
out=$(run summary --file "$T/huge.md"); check_rc "a record too big to answer is tooling" 2 "$?"
check "and says which record it could not answer" "cannot build the summary of $T/huge.md" "$(jq -r .error <<<"$out")"
printf '\n```\nunclosed\n' >> "$rf"
run summary --file "$rf" >/dev/null; check_rc "a record an open fence swallows is unreadable, not empty" 2 "$?"
check "--help documents both verbs" 2 "$(run --help | grep -c -e '^ *tasks: {run_file' -e '^ *summary: {run_file')"
finish
