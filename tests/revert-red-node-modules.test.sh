#!/usr/bin/env bash
# skills/ship-run/scripts/revert-red.sh on a JavaScript test (#1663): the temp
# worktree holds a copy of the checkout's node_modules, `--cwd` runs the command
# from the test's package, a workspace package read through node_modules is the
# worktree's own, and the checkout's node_modules comes through untouched. Driven
# against a two-package fixture repo laid out as pnpm lays one out, whose
# `origin/HEAD` is set by hand; its packages are hand-made, so nothing installs.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

script=$PWD/skills/ship-run/scripts/revert-red.sh
runfile=$PWD/skills/ship-run/scripts/run-file.sh
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT
export TMPDIR=$T/tmp
mkdir "$TMPDIR"

repo=$T/repo
git init -q -b main "$repo"
git -C "$repo" config user.email t@example.com
git -C "$repo" config user.name t
git -C "$repo" config commit.gpgsign false
mkdir -p "$repo/pkg/test" "$repo/lib"
echo 'node_modules/' > "$repo/.gitignore"
echo '{"name":"pkg"}' > "$repo/pkg/package.json"
echo '{"name":"@ws/lib","main":"index.js"}' > "$repo/lib/package.json"
echo 'module.exports = 1' > "$repo/pkg/src.js"
echo 'module.exports = 1' > "$repo/lib/index.js"
git -C "$repo" add -A && git -C "$repo" commit -qm base
git -C "$repo" update-ref refs/remotes/origin/main HEAD
git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
echo 'module.exports = 2' > "$repo/pkg/src.js"
echo 'module.exports = 2' > "$repo/lib/index.js"
git -C "$repo" add -A && git -C "$repo" commit -qm fix
# a: the package's own source and an installed package. ws: another workspace
# package through node_modules. phantom: that package through NODE_PATH alone.
# alias, top: the same through an alias folder. writes: a run that edits an installed package's file.
echo "require('dep'); process.exit(require('../src.js') === 2 ? 0 : 1)" > "$repo/pkg/test/a.test.js"
echo "process.exit(require('@ws/lib') === 2 ? 0 : 1)" > "$repo/pkg/test/ws.test.js"
echo "process.exit(require('alias') === 2 ? 0 : 1)" > "$repo/pkg/test/alias.test.js"
echo "process.exit(require('alias/lib/index.js') === 2 ? 0 : 1)" > "$repo/pkg/test/top.test.js"
echo "process.exit(require('phantom') === 2 ? 0 : 1)" > "$repo/pkg/test/phantom.test.js"
echo "require('fs').appendFileSync(require.resolve('dep'), '//x'); process.exit(require('../src.js') === 2 ? 0 : 1)" > "$repo/pkg/test/writes.test.js"
echo "require('fs').writeFileSync('$T/started', ''); setTimeout(() => {}, 60000)" > "$repo/pkg/test/hang.test.js"
git -C "$repo" add -A && git -C "$repo" commit -qm test

# The installed folders: dep in the top's .pnpm store, linked into the package.
nm=$repo/pkg/node_modules
mkdir -p "$repo/node_modules/.pnpm/dep@1/node_modules/dep" "$nm/@ws" "$nm/.bin" "$repo/node_modules/hoisted"
echo 'module.exports = "dep"' > "$repo/node_modules/.pnpm/dep@1/node_modules/dep/index.js"
ln -s ../../node_modules/.pnpm/dep@1/node_modules/dep "$nm/dep"
ln -s ../../../lib "$nm/@ws/lib"
ln -s ../../lib "$repo/node_modules/hoisted/phantom"
printf '%s\n' '#!/bin/sh' "NODE_PATH='$repo/node_modules/hoisted' exec node \"\$@\"" > "$nm/.bin/runner"
chmod +x "$nm/.bin/runner"
# snapshot: every entry of both installed folders, its link target, its content.
snapshot() {
  (cd "$repo" && find node_modules pkg/node_modules | sort | while IFS= read -r e; do
    if [ -L "$e" ]; then printf '%s -> %s\n' "$e" "$(readlink "$e")"
    elif [ -f "$e" ]; then printf '%s %s\n' "$e" "$(git hash-object "$e")"
    else printf '%s\n' "$e"; fi
  done)
}
before=$(snapshot)

rr() { out=$(cd "$repo" && bash "$script" "$@" 2>"$T/err"); status=$?; }
error() { jq -r '.error // empty' <<<"$out"; }

# --- the installed packages are there, and --cwd runs from the package ---------

rr pkg/test/a.test.js pkg/src.js -- node pkg/test/a.test.js
check_rc "a test that needs an installed package goes red on the revert" 0 "$status"
rr pkg/test/a.test.js pkg/src.js --cwd pkg -- node test/a.test.js
check_rc "a command run from the package names the test from there" 0 "$status"
check "and the verdict carries the folder" \
  '{"test":"pkg/test/a.test.js","paths":["pkg/src.js"],"red":true,"command":["node","test/a.test.js"],"cwd":"pkg"}' \
  "$(jq -c . <<<"$out")"
rr ./pkg/test/a.test.js pkg/src.js --cwd ./pkg/ -- node ./test/a.test.js
check_rc "a leading ./ and a trailing / on the folder change nothing" 0 "$status"
rr pkg/test/a.test.js pkg/src.js --cwd . -- node pkg/test/a.test.js
check_rc "--cwd . is the top" 0 "$status"
rr pkg/test/a.test.js pkg/src.js --cwd pkg -- node test/ws.test.js
check_rc "a command naming another test is refused under --cwd" 2 "$status"
check "and the refusal gives the path the command must name" \
  "the command after -- must name test/a.test.js as one of its words (or a node ID under it, test/a.test.js::<name>), so its red is that test's" \
  "$(error)"
rr pkg/test/a.test.js pkg/src.js --cwd pkg -- node pkg/test/a.test.js
check_rc "the repo-relative path under --cwd names another file and is refused" 2 "$status"
rr pkg/test/a.test.js pkg/src.js --cwd lib -- node test/a.test.js
check_rc "a folder that does not hold the test is refused" 2 "$status"
check "and the refusal says so" \
  "--cwd lib does not hold pkg/test/a.test.js: name the folder under the repo root that the test's own path starts with" "$(error)"

rr pkg/test/a.test.js pkg/src.js --cwd / -- node pkg/test/a.test.js
check_rc "an absolute folder is refused" 2 "$status"

rf=$(cd "$repo" && bash "$runfile" init 7 --scratchpad "$T/sp" --state 4=open | jq -r .run_file)
out=$(cd "$repo" && bash "$runfile" prove pkg/test/a.test.js pkg/src.js --cwd pkg --file "$rf" -- node test/a.test.js 2>/dev/null); status=$?
check_rc "prove takes --cwd" 0 "$status"
check "and its line names the test from the repo's top" \
  "Reverted-fix: pkg/test/a.test.js: red at $(git -C "$repo" rev-parse HEAD) reverting pkg/src.js" \
  "$(grep '^Reverted-fix: ' "$rf")"

# --- a workspace package resolves to the worktree's copy -----------------------

rr pkg/test/ws.test.js lib/index.js --cwd pkg -- node test/ws.test.js
check_rc "a fix in a workspace package is red through a relative link" 0 "$status"
rr pkg/test/phantom.test.js lib/index.js --cwd pkg -- node_modules/.bin/runner test/phantom.test.js
check_rc "a .bin script naming the checkout is read as the worktree's" 0 "$status"
rm "$nm/@ws/lib" && ln -s "$repo/lib" "$nm/@ws/lib"
rr pkg/test/ws.test.js lib/index.js --cwd pkg -- node test/ws.test.js
check_rc "and through an absolute link into the checkout" 0 "$status"
# An installed copy of the package holds HEAD's code whatever is reverted.
rm "$nm/@ws/lib" && cp -R "$repo/lib" "$nm/@ws/lib"
rr pkg/test/ws.test.js lib/index.js --cwd pkg -- node test/ws.test.js
check_rc "a green read from an installed copy of the package is refused" 2 "$status"
check "and the refusal names the copy and gives no verdict" \
  "true pkg/test/ws.test.js stays green, but pkg/node_modules/@ws/lib is an installed copy" \
  "$(jq -r '"\(has("red") | not) \(.error)"' <<<"$out" | cut -c1-87)"
# A link out of the repo, as a global link leaves, is a copy too.
mkdir "$T/global" && cp -R "$repo/lib" "$T/global/lib"
rm -r "$nm/@ws/lib" && ln -s "$T/global/lib" "$nm/@ws/lib"
rr pkg/test/ws.test.js lib/index.js --cwd pkg -- node test/ws.test.js
check_rc "and so is one read through a link that leaves the repo" 2 "$status"
check "and the refusal names the folder the link reached" yes "$(grep -qF "$T/global/lib is an installed copy" <<<"$(error)" && echo yes || echo no)"
rr pkg/test/ws.test.js pkg/src.js --cwd pkg -- node test/ws.test.js
check_rc "a green with no copy of the reverted package is the verdict it was" 1 "$status"
rm "$nm/@ws/lib" && ln -s ../../../lib "$nm/@ws/lib"

# The same copy under an alias, which the test imports by that name.
cp -R "$repo/lib" "$nm/alias"
rr pkg/test/alias.test.js lib/index.js --cwd pkg -- node test/alias.test.js
check_rc "a green read from a copy under another folder name is refused" 2 "$status"
check "and the refusal names that folder" yes "$(grep -q 'pkg/node_modules/alias is an installed copy' <<<"$(error)" && echo yes || echo no)"
# The same copy where Yarn's pnpm linker keeps it, not directly in node_modules.
rm -r "$nm/alias" && mkdir -p "$nm/.store/lib-file" && cp -R "$repo/lib" "$nm/.store/lib-file/package"
ln -s .store/lib-file/package "$nm/alias"
rr pkg/test/alias.test.js lib/index.js --cwd pkg -- node test/alias.test.js
check_rc "a green read from a copy in a store is refused" 2 "$status"
# A search that fails is no answer, so never the green's verdict.
mkdir "$T/nogrep" && printf '%s\n' '#!/bin/sh' 'case $* in *package.json*) exit 2 ;; esac' "exec $(command -v grep) \"\$@\"" > "$T/nogrep/grep" && chmod +x "$T/nogrep/grep"
out=$(cd "$repo" && PATH="$T/nogrep:$PATH" bash "$script" pkg/test/a.test.js lib/index.js --cwd pkg -- node test/a.test.js 2>/dev/null); status=$?
check_rc "a search of the installed packages that fails is tooling" 2 "$status"
check "and says which search" "cannot search the packages in the copied node_modules" "$(error)"
# Nor is a package.json that does not parse: the copy's, then the package's own.
echo '{"name":"@ws/lib",' > "$nm/.store/lib-file/package/package.json"
rr pkg/test/a.test.js lib/index.js --cwd pkg -- node test/a.test.js
check_rc "an installed package.json that does not parse is tooling" 2 "$status"
check "and the refusal names it" yes "$(grep -q '^cannot read the package name in .*/lib-file/package/package.json$' <<<"$(error)" && echo yes || echo no)"
rm -r "$nm/alias" "$nm/.store"
echo '{"name":"@ws/lib",' > "$repo/lib/package.json"
git -C "$repo" commit -qam broken
rr pkg/test/a.test.js lib/index.js --cwd pkg -- node test/a.test.js
check_rc "nor is the reverted package's own" 2 "$status"
check "and the refusal names that one" "cannot read the package name in lib/package.json at HEAD" "$(error)"
echo '{"name":"@ws/lib","main":"index.js"}' > "$repo/lib/package.json"
git -C "$repo" commit -qam mended
# A relative link to a folder beside the repo, which a copy elsewhere would miss.
mkdir "$T/beside" && echo 'module.exports = 2' > "$T/beside/index.js"
ln -s ../../../beside "$nm/phantom"
rr pkg/test/phantom.test.js pkg/src.js --cwd pkg -- node test/phantom.test.js
check_rc "a relative link out of the repo still resolves: green, so exit 1" 1 "$status"
rm "$nm/phantom"
# An absolute link to the checkout itself, under an alias.
ln -s "$repo" "$nm/alias"
rr pkg/test/top.test.js lib/index.js --cwd pkg -- node test/top.test.js
check_rc "a link to the checkout's own top is read as the worktree's" 0 "$status"
rm "$nm/alias"

# --- the checkout's node_modules is never written ------------------------------

rr pkg/test/writes.test.js pkg/src.js --cwd pkg -- node test/writes.test.js
check_rc "a test that writes into an installed package still proves its fix" 0 "$status"
# The same write through links into the checkout: spelled plainly, and through a
# second name for the repo.
ln -s "$repo" "$T/byname"
rm "$nm/dep"
for base in "$repo" "$T/byname"; do
  ln -s "$base/node_modules/.pnpm/dep@1/node_modules/dep" "$nm/dep"
  rr pkg/test/writes.test.js pkg/src.js --cwd pkg -- node test/writes.test.js
  check_rc "a write through an absolute link still proves the fix (${base##*/})" 0 "$status"
  rm "$nm/dep"
done
ln -s ../../node_modules/.pnpm/dep@1/node_modules/dep "$nm/dep"
# A package outside the checkout, laid out as a store shared between checkouts:
# dep reads a sibling, itself a link to another folder of the store.
mkdir -p "$T/store/dep/node_modules/dep" "$T/store/sib/node_modules/sib"
echo 'module.exports = require("sib")' > "$T/store/dep/node_modules/dep/index.js"
echo 'module.exports = "sib"' > "$T/store/sib/node_modules/sib/index.js"
ln -s ../../sib/node_modules/sib "$T/store/dep/node_modules/sib"
stored=$(cat "$T/store/dep/node_modules/dep/index.js" "$T/store/sib/node_modules/sib/index.js")
rm "$nm/dep" && ln -s "$T/store/dep/node_modules/dep" "$nm/dep"
echo "for (const m of ['dep', require('fs').realpathSync(require.resolve('dep') + '/../../sib/index.js')]) { require(m); require('fs').appendFileSync(require.resolve(m), '//x') }; process.exit(require('../src.js') === 2 ? 0 : 1)" > "$repo/pkg/test/outside.test.js"
git -C "$repo" add -A && git -C "$repo" commit -qm outside
rr pkg/test/outside.test.js pkg/src.js --cwd pkg -- node test/outside.test.js
check_rc "a package linked from outside the checkout resolves its own packages" 0 "$status"
check "and a write into either is not made outside" "$stored" \
  "$(cat "$T/store/dep/node_modules/dep/index.js" "$T/store/sib/node_modules/sib/index.js")"
rm "$nm/dep" && ln -s ../../node_modules/.pnpm/dep@1/node_modules/dep "$nm/dep"
# A link to a folder that holds the checkout would copy it into itself.
ln -s "$T" "$nm/above"
rr pkg/test/a.test.js pkg/src.js --cwd pkg -- node test/a.test.js
check_rc "a link to a folder that holds the checkout is refused" 2 "$status"
check "and the refusal names the link" yes "$(grep -q '^the installed link pkg/node_modules/above reaches ' <<<"$(error)" && echo yes || echo no)"
rm "$nm/above"
# A read-only package folder is copied writable, or the temp tree would stay.
if [ "$(id -u)" -ne 0 ]; then
chmod 555 "$repo/node_modules/.pnpm/dep@1/node_modules/dep"
rr pkg/test/a.test.js pkg/src.js --cwd pkg -- node test/a.test.js
check_rc "a read-only package folder changes nothing" 0 "$status"
chmod 755 "$repo/node_modules/.pnpm/dep@1/node_modules/dep"
chmod 555 "$nm/.bin/runner"
rr pkg/test/phantom.test.js lib/index.js --cwd pkg -- node_modules/.bin/runner test/phantom.test.js
check_rc "nor does a read-only script" 0 "$status"
chmod 755 "$nm/.bin/runner"
check "and leaves no temp directory" "" "$(ls -A "$TMPDIR")"
else
  skipped "a read-only package folder changes nothing: root removes one anyway"
fi
check "and the checkout's node_modules is unchanged after every run" "$before" "$(snapshot)"
check "no temp directory remains" "" "$(ls -A "$TMPDIR")"
# A checkout whose node_modules is a link, to a folder of another name.
mv "$repo/node_modules" "$T/deps" && ln -s "$T/deps" "$repo/node_modules"
rm "$nm/dep" && ln -s "$T/deps/.pnpm/dep@1/node_modules/dep" "$nm/dep"
held=$(git hash-object "$T/deps/.pnpm/dep@1/node_modules/dep/index.js")
rr pkg/test/writes.test.js pkg/src.js --cwd pkg -- node test/writes.test.js
check_rc "a linked node_modules is copied through its link" 0 "$status"
check "and the folder it links to is unchanged" "$held" "$(git hash-object "$T/deps/.pnpm/dep@1/node_modules/dep/index.js")"
rm "$repo/node_modules" "$nm/dep" && mv "$T/deps" "$repo/node_modules"
ln -s ../../node_modules/.pnpm/dep@1/node_modules/dep "$nm/dep"
# A worktree inside its checkout, whose top node_modules is the checkout's and
# whose package's script names the worktree: the inner path wins.
git -C "$repo" worktree add -q "$repo/wts/x" 2>/dev/null
ln -s "$repo/node_modules" "$repo/wts/x/node_modules"
cp -RP "$nm" "$repo/wts/x/pkg/node_modules"
sed "s#$repo/#$repo/wts/x/#" "$nm/.bin/runner" > "$repo/wts/x/pkg/node_modules/.bin/runner"
rm "$repo/wts/x/pkg/node_modules/@ws/lib" && ln -s "$repo/lib" "$repo/wts/x/pkg/node_modules/@ws/lib"
for t in phantom.test.js ws.test.js; do
  out=$(cd "$repo/wts/x" && bash "$script" "pkg/test/$t" lib/index.js --cwd pkg -- node_modules/.bin/runner "test/$t" 2>/dev/null); status=$?
  check_rc "a worktree linking its checkout's node_modules reads its own code ($t)" 0 "$status"
done
git -C "$repo" worktree remove --force "$repo/wts/x"
# A TMPDIR holding `&`, which Bash 5.2 reads as the match in a replacement.
mkdir "$T/a&b"
out=$(cd "$repo" && TMPDIR="$T/a&b" bash "$script" pkg/test/phantom.test.js lib/index.js --cwd pkg -- node_modules/.bin/runner test/phantom.test.js 2>/dev/null); status=$?
check_rc "a temp path holding & is written into the scripts as it is" 0 "$status"
# One holding a quote would end the script's own quoting.
mkdir "$T/a'b"
out=$(cd "$repo" && TMPDIR="$T/a'b" bash "$script" pkg/test/phantom.test.js lib/index.js --cwd pkg -- node_modules/.bin/runner test/phantom.test.js 2>/dev/null); status=$?
check_rc "a temp path holding a quote is refused where a script needs it" 2 "$status"
check "and the refusal says what to change" yes "$(grep -q 'point TMPDIR at a path without one$' <<<"$(error)" && echo yes || echo no)"
# A copy that fails is tooling, never a run without its packages.
mkdir "$T/bin" && printf '%s\n' '#!/bin/sh' 'exit 1' > "$T/bin/cp" && chmod +x "$T/bin/cp"
out=$(cd "$repo" && PATH="$T/bin:$PATH" bash "$script" pkg/test/a.test.js pkg/src.js -- node pkg/test/a.test.js 2>/dev/null); status=$?
check_rc "a copy that fails is tooling" 2 "$status"
check "and the refusal points at TMPDIR" yes "$(grep -q 'point TMPDIR at a disk with room for it' <<<"$(error)" && echo yes || echo no)"
# A copy of the scripts without the piece that copies refuses, even for a test
# that needs no package.
cp -R skills/ship-run/scripts "$T/partial" && rm "$T/partial/revert-red.d/node-modules.sh"
echo "process.exit(require('../src.js') === 2 ? 0 : 1)" > "$repo/pkg/test/bare.test.js"
git -C "$repo" add -A && git -C "$repo" commit -qm bare
out=$(cd "$repo" && bash "$T/partial/revert-red.sh" pkg/test/bare.test.js pkg/src.js -- node pkg/test/bare.test.js 2>/dev/null); status=$?
check_rc "a missing revert-red.d piece is tooling" 2 "$status"
check "and the refusal names it" "cannot source revert-red.d/node-modules.sh" "$(error)"
# The test runs in its own process group, so the whole call is interrupted.
set -m
(cd "$repo" && exec bash "$script" pkg/test/hang.test.js pkg/src.js --cwd pkg -- node test/hang.test.js) >/dev/null 2>&1 &
pid=$!
set +m
for _ in $(seq 100); do [ ! -e "$T/started" ] || break; sleep 0.1; done
check "the interrupted run had started its test" yes "$([ -e "$T/started" ] && echo yes || echo no)"
kill -TERM -- "-$pid"; wait "$pid" 2>/dev/null
check "an interrupted run leaves the checkout's node_modules unchanged" "$before" "$(snapshot)"
check "and no temp directory" "" "$(ls -A "$TMPDIR")"

finish
