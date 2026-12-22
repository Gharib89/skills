#!/usr/bin/env bash
# `node_suite` in tests/lib.sh: what a red Node suite says on stderr. The Node
# here is the real one, so a release that changes its default reporter is red
# here rather than an empty report in a CI log.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

d=$(mktemp -d) || exit 2
trap 'rm -rf "$d"' EXIT

cat > "$d/nested.test.mjs" <<'JS'
import test from 'node:test'
import assert from 'node:assert/strict'
test('a passing one', () => {})
test('a group', async (t) => {
  await t.test('the one that fails', () => assert.deepEqual({ kept: 1 }, { kept: 2 }))
})
for (let i = 0; i < 9; i++) test(`also fails ${i}`, () => assert.fail('later detail'))
JS
cat > "$d/decoy.test.mjs" <<'JS'
import test from 'node:test'
import assert from 'node:assert/strict'
test('quotes TAP', () => assert.fail('child said:\nnot ok 3 - decoy\n...\nthe cause'))
test('the second failure', () => assert.fail('x'))
JS
cat > "$d/todo.test.mjs" <<'JS'
import test from 'node:test'
import assert from 'node:assert/strict'
test('expected to fail', { todo: true }, () => assert.fail('later'))
test('the real failure', () => assert.fail('x'))
JS
echo "import test from 'node:test'; test('noisy', () => console.error('Error: harmless'))" > "$d/a-noisy.test.mjs"
echo "import './nope.mjs'" > "$d/load.test.mjs"
echo "import test from 'node:test'; test('passes', () => {})" > "$d/green.test.mjs"

# <file>...: the suite's stderr in $err, its verdict in $rc.
suite() { err=$( (node_suite 'the suite' "${@/#/$d/}"; finish) 2>&1 >/dev/null); rc=$?; }
has() { grep -qF -- "$1" <<<"$err" && echo yes || echo no; }

suite nested.test.mjs
check_rc "a failing Node test fails the suite" 1 "$rc"
check "the failing test is named" yes "$(has 'not ok 1 - the one that fails')"
check "with where it is" yes "$(has 'nested.test.mjs:5:')"
check "and what differed" yes "$(has 'kept: 2')"
check "a passing test is not listed" no "$(has 'a passing one')"
check "only the first failure's detail is printed" no "$(has 'later detail')"
check "five failures are named, the group among them, of eleven" 5 "$(grep -c '^ *not ok ' <<<"$err")"
check "the whole of it is inside the 20 lines tests/run.sh repeats" yes \
  "$([ "$(wc -l <<<"$err")" -le 20 ] && echo yes || echo no)"

suite load.test.mjs
check "a file that does not load says why" yes "$(has 'ERR_MODULE_NOT_FOUND')"

suite a-noisy.test.mjs load.test.mjs
check "even after a passing test wrote an error of its own" yes "$(has 'ERR_MODULE_NOT_FOUND')"
check "which is not printed" no "$(has 'harmless')"

suite decoy.test.mjs
check "TAP quoted in a message does not end its detail" yes "$(has 'the cause')"
check "nor hide the next failure" yes "$(has 'not ok 2 - the second failure')"

suite todo.test.mjs
check "a todo test's failure is not listed" no "$(has 'expected to fail')"
check "the real one is" yes "$(has 'the real failure')"

suite gone.test.mjs
check_rc "a missing file fails the suite" 1 "$rc"
check "and Node's own message is kept" yes "$(has 'Could not find')"

suite green.test.mjs
check_rc "a green suite passes" 0 "$rc"
check "and says nothing" '' "$err"

finish
