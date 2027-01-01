#!/usr/bin/env bash
# The fixture the revert-red tests on a JavaScript repo share, sourced from the
# repo's top after tests/lib.sh: a two-package repo laid out as pnpm lays one out,
# whose `origin/HEAD` is set by hand; its packages are hand-made, so nothing
# installs. Sets script, T (removed on exit), TMPDIR, repo, nm (the package's
# node_modules) and before (a snapshot of both installed folders).
# shellcheck disable=SC2034 # the sourcing test reads script, nm, before, out and status

script=$PWD/skills/ship-run/scripts/revert-red.sh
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
