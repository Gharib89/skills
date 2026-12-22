#!/usr/bin/env bash
# tests/run.sh's shard selection, which `check-full`'s matrix runs the suite
# through: SHIP_TEST_SHARD=<i>/<n> keeps every n-th file from the i-th. The
# subject is that the shards partition the suite, a file added later included,
# and that a shard CI cannot mean is refused rather than run as nothing.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

d=$(mktemp -d) || exit 2
trap 'rm -rf "$d"' EXIT

# <runner> <n>: what the n shards list between them, sorted, repeats kept.
all_shards() {
  local i
  for ((i = 1; i <= $2; i++)); do SHIP_TEST_SHARD=$i/$2 bash "$1" --list || echo "shard $i/$2 failed"; done | sort
}
suite() { printf '%s\n' tests/*.test.sh | sort; }

check "--list with no shard names the whole suite" "$(suite)" "$(bash tests/run.sh --list | sort)"
for n in 1 2 5 8; do
  check "$n shards list every test file of the suite exactly once" "$(suite)" "$(all_shards tests/run.sh "$n")"
done

# A fixture tree holds a copy of the runner, so its glob lands there.
mkdir -p "$d/tests"
cp tests/run.sh tests/host-stub.sh "$d/tests/"
for t in 01 02 03 05 06; do
  printf '#!/usr/bin/env bash\necho "shard=${SHIP_TEST_SHARD-unset}"\n' > "$d/tests/$t.test.sh"
done
fixture_suite() { (cd "$d" && suite); }
check "the fixture's shards hold every file once" "$(fixture_suite)" "$(all_shards "$d/tests/run.sh" 2)"
cp "$d/tests/01.test.sh" "$d/tests/04.test.sh"
check "a file added later lands in exactly one shard" "$(fixture_suite)" "$(all_shards "$d/tests/run.sh" 2)"

out=$(SHIP_TEST_SHARD=2/2 bash "$d/tests/run.sh" 2>&1); rc=$?
check_rc "a shard of passing files passes" 0 "$rc"
check "a shard runs the files it lists, and hands none of them its own shard" \
  'shard=unset
ok   tests/02.test.sh
shard=unset
ok   tests/04.test.sh
shard=unset
ok   tests/06.test.sh
3 passed, 0 failed' "$out"

for bad in 0/2 3/2 1/0 1 /2 1/ a/b 01/2 '1/2/3'; do
  out=$(SHIP_TEST_SHARD=$bad bash "$d/tests/run.sh" --list 2>/dev/null); rc=$?
  check_rc "SHIP_TEST_SHARD=$bad is refused" 2 "$rc"
  check "SHIP_TEST_SHARD=$bad lists nothing" '' "$out"
done
SHIP_TEST_SHARD=7/7 bash "$d/tests/run.sh" >/dev/null 2>&1; rc=$?
check_rc "a shard left with no file is refused, never a pass over nothing" 2 "$rc"

finish
