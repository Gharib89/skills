#!/usr/bin/env bash
# #1483: the unattended hand-back posts `run-file gate summary`'s evidence and
# ends on its `closing_line`, so a held gate is never reported ready to merge. A
# held criterion and a reviewer hold each name the finding and close on the held
# line; unreadable CI evidence is exit 2 whose JSON still carries the
# unavailable line; a clean gate closes on the ready line.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/run-file-lib.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
bin=$tmp/bin repo=$tmp/repo
mkdir -p "$bin" "$repo/docs/agents"
cp -r skills/ship-run/scripts/run-file.sh skills/ship-run/scripts/_lib.sh skills/ship-run/scripts/lib "$bin/"
git init -q "$repo"
cat > "$bin/read-pr.sh" <<STUB
#!/usr/bin/env bash
printf '{"head_sha":"%s"}\n' "\$(cat "$tmp/pr-head")"
STUB
chmod +x "$bin/read-pr.sh"
cat > "$repo/docs/agents/ship.md" <<'PROFILE'
## PR
Merge: on-clean-gate

## CI
Legs:
  test: prove the change

## Reviewers
### primary
Trigger: on-request
Fallback-for: None.
PROFILE
head=$(run_file_commit_profile "$repo" "$tmp/origin.git") || exit 2
printf '%s\n' "$head" > "$tmp/pr-head"
ci='{"status":"green","head_sha":"'$head'","checks":[{"name":"test","status":"success"}],"legs":["test"],"missing_legs":[],"failing":[],"non_leg_failing":[],"unlisted":[],"waited_s":0}'

ready='Ready to merge: a human merges from the PR.'
n=0
case_rf() { # case_rf <criterion-2 line> <reviewer lines...>: a Run file with its ci-wait.json
  n=$((n + 1))
  rf=$(printf '%s\n' '- [ ] first' '- [ ] second' \
    | bash "$bin/run-file.sh" init "h$n" --scratchpad "$tmp/sp" --criteria - --state 0=done --state 4=done | jq -r .run_file)
  local c2=$1; shift
  printf '%s\n' 'Round: self-review 1: no findings' 'Stop: self-review: tree unchanged' 'Criterion 1: met: ok' "$c2" "$@" '## Local gate' "- 10:00 $head pass {\"secrets\":\"pass\"}" >> "$rf"
  printf '%s\n' "$ci" > "$(dirname "$rf")/ci-wait.json"
}
summary() { out=$(cd "$repo" && bash "$bin/run-file.sh" gate summary 7 --file "$rf" 2>/dev/null); status=$?; }
reviewed=('Round: primary 1: clean' "Stop: primary: tree unchanged at $head")

case_rf 'Criterion 2: met: ok' "${reviewed[@]}"; summary
check_rc "a clean gate: exits 0" 0 "$status"
check "and closes on the ready line" "$ready" "$(jq -r .closing_line <<<"$out")"

case_rf 'Criterion 2: not met: a human must rotate the token' "${reviewed[@]}"; summary
check_rc "a held criterion: exits 1" 1 "$status"
check "the finding is the unmet criterion" 'criterion 2 (second): not met: a human must rotate the token' "$(jq -r .unmet_criteria_line <<<"$out")"
check "the closing line is not the ready line" false "$(jq --arg r "$ready" '.closing_line == $r' <<<"$out")"
check "it says the gate holds" 'Not ready: the clean gate holds; settle or waive each item under Clean gate held by, then merge.' "$(jq -r .closing_line <<<"$out")"

case_rf 'Criterion 2: met: ok'; summary
check_rc "a reviewer hold: exits 1" 1 "$status"
check "the finding names the reviewer" yes "$(jq -r '.clean_gate_held_by_line | if test("primary") then "yes" else "no" end' <<<"$out")"
check "and the closing line holds" 'Not ready: the clean gate holds; settle or waive each item under Clean gate held by, then merge.' "$(jq -r .closing_line <<<"$out")"

case_rf 'Criterion 2: met: ok' "${reviewed[@]}"; rm "$(dirname "$rf")/ci-wait.json"; summary
check_rc "no saved CI answer: exits 2" 2 "$status"
check "the error names the save" yes "$(jq -r '.error | if test("ci-wait 7 --save") then "yes" else "no" end' <<<"$out")"
check "and the closing line says unavailable" 'Not ready: the gate could not read its evidence (the error above); a run re-reads it before anyone merges.' "$(jq -r .closing_line <<<"$out")"

case_rf 'Criterion 2: met: ok' "${reviewed[@]}"; printf 'not json\n' > "$(dirname "$rf")/ci-wait.json"; summary
check_rc "an unreadable CI answer: exits 2" 2 "$status"
check "and closes on the unavailable line" 'Not ready: the gate could not read its evidence (the error above); a run re-reads it before anyone merges.' "$(jq -r .closing_line <<<"$out")"

out=$(cd "$repo" && bash "$bin/run-file.sh" gate summary 7 --file "$tmp/none/run.md" 2>/dev/null); status=$?
check_rc "no Run file at the path: exits 2" 2 "$status"
check "and closes on the unavailable line" 'Not ready: the gate could not read its evidence (the error above); a run re-reads it before anyone merges.' "$(jq -r .closing_line <<<"$out")"

finish
