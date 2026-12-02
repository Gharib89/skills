#!/usr/bin/env bash
# preflight's version: ship's own `metadata.version`, printed in every verdict,
# with a profile and without one and on a host-unreachable stop, so a run reads the version it records in its
# first reply and merge summary from preflight alone (#1486).
#
# Driven over the Host fake inside a throwaway GitHub-origin checkout.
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
printf 'copilot-pull-request-reviewer[bot]\n' > "$SHIP_FAKE/host_copilot_login.1.json"
preflight() { ( cd "$repo" && bash "$scripts/preflight.sh" none 2>/dev/null ); }
want=$(sed -n 's/^  version: //p' skills/ship-run/SKILL.md)

check "the version is read off SKILL.md" true "$([ -n "$want" ] && echo true || echo false)"
check "no profile: the version is printed" "$want" "$(preflight | jq -r .version)"
printf '## Reviewers\n\nNone.\n' > "$repo/docs/agents/ship.md"
check "a profile: the version is printed" "$want" "$(preflight | jq -r .version)"
printf 'false\n' > "$SHIP_FAKE/host_can_push.1.json"
check "host-unreachable: the version is printed" "$want" "$(preflight | jq -r .version)"
finish
