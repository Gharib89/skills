#!/usr/bin/env bash
# Run every tests/*.test.sh from the repo root. A test file is a standalone bash
# script: it sources the function under test and asserts on strings, runs a gate
# script against a fixture and asserts on its exit code, or invokes a mechanic
# malformed and asserts on the usage error its guard prints. None reaches a host,
# and `tests/host-stub.sh` is what holds them to it: a `gh`, an `az` and a
# `herdr` (the live Herdr server drive-session drives, reached the same way)
# that record the call and fail sit in front of PATH, and a file whose run
# leaves entries in the log fails here whatever its own cases said. The local
# gate's `tests` gate is this script.
#
# Files run concurrently, at most $SHIP_TEST_JOBS at once (default: the CPU
# count). The suite is CPU-bound, not idle on subprocesses: the 98 super-agent
# files used 1120 s of user+sys CPU in a 134 s run at 12 workers, about 8.4 of
# 12 cores busy (`/usr/bin/time` on one run of this script), and the same files
# in a serial loop took a median 910 s against 130 s here (5 runs each,
# alternating). Each file gets a host log and output files of its own, so the
# host check still names the file that made the call, and the report is printed
# once every file has finished, in file order, whichever finished first.
#
#   tests/run.sh [--list] [<test file>...]
#
# --list prints the files that would run, one per line, and runs none.
# SHIP_TEST_SHARD=<i>/<n> keeps every n-th of the files, from the i-th: CI's
# `check-tests` matrix runs one shard a job. Taking them in turn, not in blocks,
# spreads a family of slow files (the names sort together) over the shards.
#
# With test files named, only those run (the turn rung's shell row passes the
# ones an edit can break); the host stub and the report are the same.
#
# stdout: one line per test file, after any `skipped` lines it printed, then a
#         count, then up to 20 stderr lines of each failing file, then each
#         failing file again
# stderr: each failing case, named, from the test file itself
# exit: 0 every case passed · 1 a case failed · 2 no test files found, a bad
#       $SHIP_TEST_JOBS, or a bad $SHIP_TEST_SHARD or one that holds no file
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

list=''
[ "${1:-}" = --list ] && { list=1; shift; }

shopt -s nullglob
files=(tests/*.test.sh)
# Test files named on the command line replace the whole suite.
[ "$#" -eq 0 ] || files=("$@")
[ "${#files[@]}" -gt 0 ] || { echo "no test files under tests/" >&2; exit 2; }
if [ -n "${SHIP_TEST_SHARD:-}" ]; then
  [[ $SHIP_TEST_SHARD =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" -le "${BASH_REMATCH[2]}" ] \
    || { echo "SHIP_TEST_SHARD must be <i>/<n> with 1 <= i <= n, got '$SHIP_TEST_SHARD'" >&2; exit 2; }
  shard=()
  for ((n = BASH_REMATCH[1] - 1; n < ${#files[@]}; n += BASH_REMATCH[2])); do shard+=("${files[n]}"); done
  [ "${#shard[@]}" -gt 0 ] || { echo "shard $SHIP_TEST_SHARD holds none of the ${#files[@]} test files" >&2; exit 2; }
  files=("${shard[@]}")
fi
# A test that drives a copy of this runner means its own files, not the shard.
unset SHIP_TEST_SHARD
[ -z "$list" ] || { printf '%s\n' "${files[@]}"; exit 0; }

source tests/host-stub.sh
# `wait -n`, which the worker pool throttles on, arrived in Bash 4.3.
[ "${BASH_VERSINFO[0]}${BASH_VERSINFO[1]}" -ge 43 ] || { echo "tests/run.sh needs Bash 4.3 or newer, got $BASH_VERSION" >&2; exit 2; }
workers=${SHIP_TEST_JOBS:-$(nproc 2>/dev/null || echo 1)}
[[ $workers =~ ^[1-9][0-9]*$ ]] || { echo "SHIP_TEST_JOBS must be a positive integer, got '$workers'" >&2; exit 2; }
stub=$(mktemp -d) || exit 2
trap 'rm -rf "$stub"' EXIT
ship_test_host_stub "$stub" || exit 2
# In front of PATH, so a test reaching for `gh`, `az` or `herdr` finds the stub.
# A test needing one to answer prepends its own fake, later and therefore earlier.
export PATH="$stub:$PATH"

# <n> <file>: one file, its host log and its output kept apart from every other's.
run_one() {
  local n=$1 t=$2
  : > "$stub/log.$n"
  local t0=${EPOCHREALTIME/./}
  SHIP_TEST_HOSTLOG="$stub/log.$n" bash "$t" > "$stub/out.$n" 2> "$stub/err.$n"
  echo $? > "$stub/rc.$n"
  echo "TIMING $(( (${EPOCHREALTIME/./} - t0) / 1000 )) $t" >> "$stub/timing"
}
for n in "${!files[@]}"; do
  while [ "$(jobs -rp | wc -l)" -ge "$workers" ]; do wait -n; done
  run_one "$n" "${files[n]}" &
done
wait

pass=0 fail=0 failed=()
for n in "${!files[@]}"; do
  t=${files[n]}
  rc=$(<"$stub/rc.$n")
  # Read per file, not once at the end, so the report names the file that made
  # the call rather than the suite that contains it. It joins the file's own
  # stderr, so the end of the report repeats it too.
  if [ -s "$stub/log.$n" ]; then
    rc=1
    { printf 'FAIL %s: reached a host; no test here may:\n' "$t"
      sed 's/^/    /' "$stub/log.$n"
    } >> "$stub/err.$n"
  fi
  cat "$stub/out.$n"; cat "$stub/err.$n" >&2
  if [ "$rc" -eq 0 ]; then
    pass=$((pass + 1)); printf 'ok   %s\n' "$t"
  else
    fail=$((fail + 1)); failed+=("$n"); printf 'FAIL %s\n' "$t"
  fi
done
printf '%d passed, %d failed\n' "$pass" "$fail"
cp "$stub/timing" "${GITHUB_STEP_SUMMARY:-/dev/null}.timing" 2>/dev/null; cat "$stub/timing" > /tmp/timing.txt
# What each failing file said, again: `scripts/check.sh` and the local gate keep
# only the report's last 40 lines, and a file early in the order is cut from it.
# At most 20 lines a file: past that, its first 5 `FAIL` or `not ok` lines (a Node
# suite names its cases with the second) and its last 15, so a case whose diff is
# long keeps its name. Several long files still overflow.
for n in ${failed[@]+"${failed[@]}"}; do
  printf -- '--- %s ---\n' "${files[n]}"
  awk '{ line[NR] = substr($0, 1, 300) }
    END { cut = NR > 20 ? NR - 15 : 0
      for (i = 1; i <= cut && n < 5; i++) if (line[i] ~ /^(FAIL| *not ok) /) { print line[i]; n++ }
      for (i = cut + 1; i <= NR; i++) print line[i] }' "$stub/err.$n"
done
# Named again last, so the names survive however much the files said.
for n in ${failed[@]+"${failed[@]}"}; do printf 'FAIL %s\n' "${files[n]}"; done
[ "$fail" -eq 0 ]
