#!/usr/bin/env bash
# preflight's check of the optional `Behind base:` line under `## PR` (#1731):
# `catch-up` and `merge` are the values `merge` reads, an absent line is
# catch-up, and any other word is a `profile invalid:` reason rather than a
# silent catch-up.
#
# Driven over the Host fake inside a throwaway GitHub-origin checkout; the
# profile carries the PR section alone, so preflight's other reasons are
# present and beside the point.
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

profile() { printf '## PR\n\n%s\n\n## Coding standards\n\ndocs/x.md\n' "$1" > "$repo/docs/agents/ship.md"; }
reason() { ( cd "$repo" && bash "$scripts/preflight.sh" none 2>/dev/null ) | jq -r '[.reasons[] | select(startswith("profile invalid: Behind base"))] | join("; ")'; }

for v in catch-up merge; do
  profile $'Merge: on-clean-gate\nBehind base: '"$v"
  check "'$v' is a value" "" "$(reason)"
done
profile $'Merge: on-clean-gate'
check "an absent line is no reason" "" "$(reason)"
for v in catchup Merge skip; do
  profile $'Behind base: '"$v"
  check "'$v' is refused" "profile invalid: Behind base: $v is not catch-up or merge" "$(reason)"
done
profile $'```\nBehind base: skip\n```'
check "a fenced line is not read" "" "$(reason)"
printf '## Coding standards\n\nBehind base: skip\n' > "$repo/docs/agents/ship.md"
check "the line under another section is not read" "" "$(reason)"

finish
