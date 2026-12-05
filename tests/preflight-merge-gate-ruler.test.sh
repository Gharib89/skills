#!/usr/bin/env bash
# preflight's check of the optional `Merge-gate ruler:` line under `## PR`
# (#1562): `owner` and `super-agent` are the values a run reads, an absent line
# is `owner`, and any other word is a `profile invalid:` reason rather than a
# silent owner. The value preflight prints as `merge_gate_ruler` is the one a
# run at a merge-gate hold goes by.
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
out() { ( cd "$repo" && bash "$scripts/preflight.sh" none 2>/dev/null ); }
reason() { out | jq -r '[.reasons[] | select(startswith("profile invalid: Merge-gate ruler"))] | join("; ")'; }
ruler() { out | jq -r '.merge_gate_ruler'; }

for v in owner super-agent; do
  profile $'Merge: on-clean-gate\nMerge-gate ruler: '"$v"
  check "'$v' is a value" "" "$(reason)"
  check "'$v' is printed as merge_gate_ruler" "$v" "$(ruler)"
done
profile $'Merge: on-clean-gate'
check "an absent line is no reason" "" "$(reason)"
check "an absent line is the owner" "owner" "$(ruler)"
for v in super_agent Owner human; do
  profile $'Merge-gate ruler: '"$v"
  check "'$v' is refused" "profile invalid: Merge-gate ruler: $v is not owner or super-agent" "$(reason)"
  check "'$v' prints no ruler" "null" "$(ruler)"
done
printf '## Coding standards\n\nMerge-gate ruler: super-agent\n' > "$repo/docs/agents/ship.md"
check "the line under another section is not read" "owner" "$(ruler)"

finish
