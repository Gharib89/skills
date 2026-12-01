#!/usr/bin/env bash
# tooling over the Host fake (tests/host-fake.sh): the clean gate replays merges
# with `git merge-tree --write-tree` (git 2.38 and later), so a git without it
# is a missing-tool reason here, at preparation, rather than a tooling exit at
# the gate. A stub git that answers `merge-tree -h` with the old usage stands
# in for the old git; every other git call goes to the real one.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/tooling.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo; export SHIP_FAKE=$work/fake
mkdir -p "$repo" "$SHIP_FAKE" "$work/bin"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
export SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh

real_git=$(command -v git)
printf '#!/usr/bin/env bash\nif [ "$1" = merge-tree ]; then echo "usage: git merge-tree <base-tree> <branch1> <branch2>"; exit 129; fi\nexec %q "$@"\n' "$real_git" > "$work/bin/git"
chmod +x "$work/bin/git"

out=$(cd "$repo" && bash "$mech"); rc=$?
check_rc "a git with merge-tree --write-tree and no host reason is ok" 0 "$rc"
check "and prints one compact line with nothing missing" '{"host":"github","missing":[],"installed":false,"ok":true}' "$out"

out=$(cd "$repo" && PATH=$work/bin:$PATH bash "$mech" 2>"$work/err"); rc=$?
check_rc "a git without merge-tree --write-tree is a missing tool" 2 "$rc"
check "named as the reason" '["git without merge-tree --write-tree (needs git 2.38 or later)"]' "$(jq -c .missing <<<"$out")"
check "and on stderr as host-unreachable" 'host-unreachable: git without merge-tree --write-tree (needs git 2.38 or later)' "$(cat "$work/err")"

finish
