#!/usr/bin/env bash
# skills/ship-run/scripts/revert-red.sh: what its copy of node_modules leaves out,
# and when the copy goes (#1750). An Android build's output inside an installed
# package is never copied; an interrupted run removes its copy, and one killed
# outright has it removed by the next run.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/revert-red-node-lib.sh

# --- a run that is stopped -----------------------------------------------------

# hang: a run waiting in its test, its process group in $pid, its copy in $held.
# It has its own process group, so the whole call is stopped.
hang() {
  rm -f "$T/started"
  set -m
  (cd "$repo" && exec bash "$script" pkg/test/hang.test.js pkg/src.js --cwd pkg -- node test/hang.test.js) >/dev/null 2>&1 &
  pid=$!
  set +m
  for _ in $(seq 100); do [ ! -e "$T/started" ] || break; sleep 0.1; done
  held=$(ls "$TMPDIR")
}
hang
check "the interrupted run had started its test" yes "$([ -e "$T/started" ] && echo yes || echo no)"
kill -TERM -- "-$pid"; wait "$pid" 2>/dev/null
check "an interrupted run leaves the checkout's node_modules unchanged" "$before" "$(snapshot)"
check "and no temp directory" "" "$(ls -A "$TMPDIR")"
hang
rr pkg/test/a.test.js pkg/src.js --cwd pkg -- node test/a.test.js
check_rc "a run beside a live one proves its fix" 0 "$status"
check "and leaves the live run's copy" "yes $held" "$([ -d "$TMPDIR/$held/tree/node_modules" ] && echo yes) $(ls "$TMPDIR")"
kill -KILL -- "-$pid"; wait "$pid" 2>/dev/null
check "a killed run leaves its copy" "$held" "$(ls "$TMPDIR")"
# A process ID from another machine or container says nothing here.
cp "$TMPDIR/$held/owner" "$T/owner" && echo "$pid elsewhere" > "$TMPDIR/$held/owner"
rr pkg/test/a.test.js pkg/src.js --cwd pkg -- node test/a.test.js
check "one another machine owns is left alone" "$held" "$(ls "$TMPDIR")"
cp "$T/owner" "$TMPDIR/$held/owner"
# Nor does a ps that cannot answer.
mkdir "$T/nops" && printf '%s\n' '#!/bin/sh' 'exit 1' > "$T/nops/ps" && chmod +x "$T/nops/ps"
out=$(cd "$repo" && PATH="$T/nops:$PATH" bash "$script" pkg/test/a.test.js pkg/src.js --cwd pkg -- node test/a.test.js 2>/dev/null); status=$?
check "nor is one removed where ps fails" "0 $held" "$status $(ls "$TMPDIR")"
# The next run may name another TMPDIR, and git may hold the worktree locked.
git -C "$repo" worktree lock "$TMPDIR/$held/tree"
mkdir "$T/tmp2"
out=$(cd "$repo" && TMPDIR=$T/tmp2 bash "$script" pkg/test/a.test.js pkg/src.js --cwd pkg -- node test/a.test.js 2>/dev/null); status=$?
check_rc "the next run proves its fix" 0 "$status"
check "and has removed the killed run's copy" "" "$(find "$TMPDIR" "$T/tmp2" -mindepth 1)"
check "and its worktree" 1 "$(git -C "$repo" worktree list | grep -c .)"

# --- native build output --------------------------------------------------------

# What an Android build wrote into an installed package stays behind, and a
# package's own `build` comes along: at its top, in an `android` folder that is no
# Gradle module, and in a package named android. cp is never given the output, so
# the disk never holds it; the package's name holds what a pattern would expand.
mkdir "$T/spy" && printf '%s\n' '#!/bin/sh' "for f; do [ ! -d \"\$f\" ] || find \"\$f\" -name '*.o'; done >> '$T/copied'" "exec $(command -v cp) \"\$@\"" > "$T/spy/cp" && chmod +x "$T/spy/cp"
native="$repo/node_modules/.pnpm/na[t]ive@1 (x)/node_modules/native"
mkdir -p "$native/android/build/out" "$native/android/.cxx/out" "$native/android/src" "$native/build" "$native/js/android/build" "$repo/node_modules/android/build"
touch "$native/android/build.gradle" "$native/android/build/out/a.o" "$native/android/.cxx/out/b.o" "$native/android/src/keep" "$native/.hidden"
mkdir -p "$nm/kts/android/build" && touch "$nm/kts/android/build.gradle.kts" "$nm/kts/android/build/c.o"
for d in "$native/build" "$native/js/android/build" "$repo/node_modules/android/build"; do echo 'module.exports = 1' > "$d/index.js"; done
ln -s "../../node_modules/.pnpm/na[t]ive@1 (x)/node_modules/native" "$nm/native"
cat > "$repo/pkg/test/native.test.js" <<'JS'
const { existsSync } = require('fs'), dir = 'node_modules/native/'
for (const m of ['native/build', 'native/js/android/build', 'android/build']) require(m)
for (const f of ['android/src/keep', 'android/build.gradle', '.hidden']) if (!existsSync(dir + f)) throw f + ' is not copied'
for (const f of [dir + 'android/build', dir + 'android/.cxx', 'node_modules/kts/android/build']) if (existsSync(f)) throw f + ' is copied'
process.exit(require('../src.js') === 2 ? 0 : 1)
JS
git -C "$repo" add -A && git -C "$repo" commit -qm native
out=$(cd "$repo" && PATH="$T/spy:$PATH" bash "$script" pkg/test/native.test.js pkg/src.js --cwd pkg -- node test/native.test.js 2>"$T/err"); status=$?
check_rc "Android build output is left out of the copy and a published build is not" 0 "$status"
check "and cp was never given it" "yes " "$([ -e "$T/copied" ] && echo yes) $(cat "$T/copied")"

finish
