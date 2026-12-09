#!/usr/bin/env bash
# preflight's check of the optional `Disposable:` line under `## Worktree`
# (#1624): a pattern `cleanup` cannot apply (empty, a leading `!` or `/`, an
# inner `/` in a pattern not ending in `/`, a nested `dir/name/` with a glob
# character or an empty, `.` or `..` segment) is a `profile invalid:` reason, so
# it stops the run before the merge instead of keeping the worktree after it.
# Driven over the Host fake, as preflight-sandbox-merge.test.sh is.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
export GIT_ALLOW_PROTOCOL=file
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
printf 'me\n'   > "$SHIP_FAKE/host_identity.1.json"
printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"

profile() { printf '## Worktree\n\nCarry: None.\n%s\n\n## Coding standards\n\ndocs/x.md\n' "$1" > "$repo/docs/agents/ship.md"; }
reason() { ( cd "$repo" && bash "$scripts/preflight.sh" none 2>/dev/null ) | jq -r '[.reasons[] | select(startswith("profile invalid: Disposable")) | sub(";.*"; "")] | join(", ")'; }

profile 'Disposable: node_modules/, supabase/.temp/, *.pyc'
check "directory names, nested directories and basename globs pass" "" "$(reason)"
profile 'Disposable: None.'
check "None. passes" "" "$(reason)"
profile ''
check "an absent line passes" "" "$(reason)"
for bad in '!x' 'a/*.log' '/gen/' 'a//b/' './supabase/.temp/' 'a/../b/' 'sup*/.temp/' 'a/b?/'; do
  profile "Disposable: node_modules/, $bad"
  check "'$bad' is refused" "profile invalid: Disposable pattern '$bad'" "$(reason)"
done
profile 'Disposable: a, , b'
check "an empty pattern is refused" "profile invalid: Disposable pattern ''" "$(reason)"

finish
