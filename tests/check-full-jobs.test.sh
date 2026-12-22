#!/usr/bin/env bash
# .github/workflows/check-full.yml against scripts/check.sh and the ship
# profile: the jobs between them run every check `full` runs, a row added later
# included, and the aggregating `check-full` job passes only when every job it
# needs did. The workflow is read as text, and the commands and the script it
# holds are run here: check.sh's over a fixture whose rows all do nothing, the
# aggregator's over the `needs` answers GitHub gives.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source skills/ship-run/scripts/_lib.sh

wf=.github/workflows/check-full.yml
d=$(mktemp -d) || exit 2
trap 'rm -rf "$d"' EXIT

jobs=$(awk '/^jobs:$/ { on = 1; next } on && /^  [^ #]/ { sub(/:.*/, ""); print $1 }' "$wf")
# <job>: the job's block, comments dropped.
job() { awk -v j="  $1:" '$0 == j { on = 1; next } on && /^  [^ #]/ { exit } on && !/^ *#/' "$wf"; }

check "the workflow's jobs" 'check-static
check-tests
check-full' "$jobs"
check "the aggregator needs every other job" \
  "$(grep -vx check-full <<<"$jobs" | paste -sd, | sed 's/,/, /g')" \
  "$(job check-full | sed -n 's/^    needs: \[\(.*\)\]$/\1/p')"
check "the aggregator runs whatever its jobs answered" 1 "$(job check-full | grep -cx '    if: always()')"
check "one shard's failure stops no other" 1 "$(job check-tests | grep -cx '      fail-fast: false')"
for j in check-static check-tests; do
  check "$j is neither conditional nor allowed to fail" 0 "$(job "$j" | grep -cE '^ *(- )?(if|continue-on-error):')"
done
check "a newer push cancels the older run" 1 "$(grep -cx '  cancel-in-progress: true' "$wf")"
check "no job renames itself, so its id is its check's name" 0 "$(grep -cE '^    name:' "$wf")"

# The matrix is 1..n with none missing: job-total is n, so a gap would leave a
# shard unrun.
shards=$(job check-tests | sed -n 's/^        shard: \[\(.*\)\]$/\1/p' | tr -d ' ')
total=$(tr ',' '\n' <<<"$shards" | wc -l | tr -d ' ')
check "the matrix numbers its shards from 1 with no gap" "$(seq 1 "$total" | paste -sd,)" "$shards"
check "a shard job takes its number from the matrix and the count from its size" 1 \
  "$(job check-tests | grep -cxF '          SHIP_TEST_SHARD: ${{ matrix.shard }}/${{ strategy.job-total }}')"

legs=$(ship_profile_legs "$(cat docs/agents/ship.md)")
for j in $jobs; do
  check "the ship profile names $j as a leg" 1 "$(grep -cx -- "$j" <<<"$legs")"
done

# --- the jobs' checks against `full`'s ----------------------------------------
# check.sh with its real row names, every command `true`, and a row added to
# each table: what a job would run if someone added one.
mkdir -p "$d/repo/scripts"
git -C "$d/repo" init -q
block() { sed -n '/^# >>> setup-harness configuration/,/^# <<< setup-harness configuration/p' scripts/check.sh; }
eval "$(block)"
{
  echo "FULL_RUN=true"
  printf "TURN_ROWS='"
  while IFS='|' read -r _ member globs typecheck tests _; do
    printf '|%s|%s|%s|%s|\n' "$member" "$globs" "${typecheck:+true}" "${tests:+true}"
  done <<<"$TURN_ROWS"
  printf "|added-member|*.zz|true|true|'\n"
  printf "FULL_ROWS='"
  sed 's/|.*/|true/' <<<"$FULL_ROWS"
  printf "added-row|true'\n"
} > "$d/config"
awk -v cfg="$d/config" '
  /^# >>> setup-harness/ { print; while ((getline line < cfg) > 0) print line; skip = 1; next }
  /^# <<< setup-harness/ { skip = 0 }
  !skip' scripts/check.sh > "$d/repo/scripts/check.sh"
chmod +x "$d/repo/scripts/check.sh"

# <args...>: the names of the checks the fixture's check.sh reports, sorted.
names() { (cd "$d/repo" && CLAUDE_CODE_REMOTE='' scripts/check.sh "$@" | jq -r '.checks | keys[]'); }
# <job>: the arguments its check.sh step passes.
args() { job "$1" | sed -n 's/^        run: scripts\/check\.sh //p'; }

full=$(names full)
check "the fixture's full rung carries the added rows" 'added-row
tests:added-member
typecheck:added-member' "$(grep added <<<"$full")"
static=$(read -ra a <<<"$(args check-static)"; names "${a[@]}")
tests=$(read -ra a <<<"$(args check-tests)"; names "${a[@]}")
check "the jobs between them run every check of the full rung once, an added row included" \
  "$full" "$(printf '%s\n%s\n' "$static" "$tests" | sort)"
check "the shards run the suite and nothing else" tests "$tests"

# --- check.sh's selection ------------------------------------------------------
for bad in 'full --only gone' 'full --skip gone' 'full --only' 'full tests' 'full --only tests extra' 'full --only tests|true'; do
  read -ra a <<<"$bad"
  out=$(cd "$d/repo" && scripts/check.sh "${a[@]}" 2>"$d/err"); rc=$?
  check_rc "check.sh $bad is refused" 2 "$rc"
  check "check.sh $bad reports no check" '' "$out"
done

# --- the aggregator over GitHub's answers ---------------------------------------
step_script "$wf" '- name: Fail unless every job this one needs succeeded' > "$d/verdict.sh"
verdict() { # <check-static's result> <check-tests' result> -> the step's exit code
  NEEDS=$(jq -cn --arg s "$1" --arg t "$2" '{"check-static": {result: $s, outputs: {}}, "check-tests": {result: $t, outputs: {}}}') \
    bash -eo pipefail "$d/verdict.sh" >"$d/verdict.out" 2>&1
  echo $?
}
check "the aggregator passes when every job succeeded" 0 "$(verdict success success)"
for r in failure cancelled skipped; do
  check "the aggregator fails when the static job is $r" 1 "$(verdict "$r" success)"
  check "the aggregator fails when the shards are $r" 1 "$(verdict success "$r")"
  check "the aggregator names the job that is $r" "check-tests: $r" "$(grep "$r" "$d/verdict.out")"
done
NEEDS='{}' bash -eo pipefail "$d/verdict.sh" >/dev/null 2>&1; rc=$?
check_rc "the aggregator fails when it needs no job" 1 "$rc"
NEEDS='' bash -eo pipefail "$d/verdict.sh" >/dev/null 2>&1; rc=$?
check "the aggregator fails when it is handed no answer" nonzero "$([ "$rc" -ne 0 ] && echo nonzero)"

finish
