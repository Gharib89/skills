#!/usr/bin/env bash
# The optional `Baselines:` line a `### <verification>` block carries after
# `Screenshots:` (#1630) is a line preflight accepts without expecting it: this
# repo's own profile gives the same preflight reasons with a block carrying
# `Screenshots:` and `Baselines:` as without. Driven over the Host fake, as
# preflight-disposable.test.sh is.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
own=$PWD/docs/agents/ship.md
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
export GIT_ALLOW_PROTOCOL=file
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
printf 'me\n'   > "$SHIP_FAKE/host_identity.1.json"
printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"
reasons() { ( cd "$repo" && bash "$scripts/preflight.sh" none 2>/dev/null ) | jq -c '.reasons'; }

cp "$own" "$repo/docs/agents/ship.md"
without=$(reasons)
awk '{ print } /^### github-mechanics$/ { print ""; print "Screenshots: the screens the change shows."; print "Baselines: e2e/**/*-snapshots/**/*.png, other/*.png" }' \
  "$own" > "$repo/docs/agents/ship.md"
check "the fixture carries both lines" 2 "$(grep -cE '^(Screenshots|Baselines): ' "$repo/docs/agents/ship.md")"
check "preflight answers" true "$(jq -e 'type == "array"' <<<"$without" >/dev/null && echo true)"
check "a block with Screenshots: and Baselines: gives the reasons one without does" "$without" "$(reasons)"

finish
