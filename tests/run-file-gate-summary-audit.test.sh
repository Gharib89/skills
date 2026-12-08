#!/usr/bin/env bash
# #1604: an audit run's verdict carries an audit section. `gate summary` on an
# audit's Run file (`ship-audit-pr-<pr>`) answers `audit` with its blockers,
# the things to weigh before merging and what stays on the machine, read from
# the `## Audit` lines `Blocker:`, `Weigh:` and `Stays:`, and each suite whose
# last line is flaky at the head added to the things to weigh, since a flake
# the merge carries is the owner's to weigh. Each list has a `_line` rendering,
# `none` when empty. Any other run's summary answers `audit: null`. Driven at
# run-file.sh over the Host fake in a throwaway checkout whose origin names
# GitHub.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/run-file-lib.sh

m=$PWD/skills/ship-run/scripts/run-file.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo; export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$SHIP_FAKE" "$repo/docs/agents"
git init -q -b main "$repo"
cat > "$repo/docs/agents/ship.md" <<'PROFILE'
## PR
Merge: human

## CI
Legs: None.
No-checks legal: yes, the repo runs no CI.

## Reviewers
### primary
Trigger: on-request
Fallback-for: None.
PROFILE
head=$(run_file_commit_profile "$repo" "$work/github.com/owner/repo.git") || exit 2
jq -n --arg h "$head" '{status: "no-checks", head_sha: $h, checks: []}' > "$work/ci.json"
jq -n --arg h "$head" '{number: 7, title: "fix: x", head_sha: $h, head_ref: "contrib/x", base_ref: "main", state: "open"}' \
  > "$SHIP_FAKE/host_pr_get.1.json"

# record <id> <lines...>: a settled Run file for <id> with the lines appended.
record() {
  local id=$1; shift
  rf=$work/records/ship-$id/run.md
  rm -rf "$work/records"; mkdir -p "$(dirname "$rf")"
  printf '%s\n' '- [x] 4 · Docs-sync + self-review (10:00→10:05)' 'Round: self-review 1: no findings' 'Stop: self-review: tree unchanged' \
    '## Local gate' "- 00:00 $head pass {\"secrets\":\"pass\"}" \
    '## Review evidence' 'Round: primary 1: all dispositioned' "Stop: primary: tree unchanged at $head" "$@" > "$rf"
  cp "$work/ci.json" "$(dirname "$rf")/ci-wait.json"
}
summary() { (cd "$repo" && bash "$m" gate summary 7 --file "$rf" 2>/dev/null); }

record audit-pr-7 '## Audit' \
  'Blocker: src/app.ts:42 retries a 4xx forever (thread https://example.invalid/r1)' \
  'Weigh: migration 20261207 applied to the shared local database; a revert does not undo it' \
  'Stays: the API key in apps/backend/.env, kept at the owner'"'"'s word' \
  '## Verification' \
  "Suite: e2e: flaky at $head: exit 1 then 0: cold bundle timed out" \
  "Suite: full: pass at $head" \
  "Suite: smoke: flaky at 0000000: exit 1 then 0: an older head" \
  "Suite: lint: flaky at $head: exit 1 then 0: first" \
  "Suite: lint: pass at $head"
out=$(summary)
check "an audit's summary carries its blockers" \
  '["src/app.ts:42 retries a 4xx forever (thread https://example.invalid/r1)"]' "$(jq -c .audit.blockers <<<"$out")"
check "the things to weigh, then each suite flaky at the head on its last line" \
  "[\"migration 20261207 applied to the shared local database; a revert does not undo it\",\"suite e2e: flaky at $head: exit 1 then 0: cold bundle timed out\"]" \
  "$(jq -c .audit.weigh <<<"$out")"
check "what stays on the machine" '["the API key in apps/backend/.env, kept at the owner'"'"'s word"]' "$(jq -c .audit.stays <<<"$out")"
check "each list renders as one line" \
  "src/app.ts:42 retries a 4xx forever (thread https://example.invalid/r1)|migration 20261207 applied to the shared local database; a revert does not undo it; suite e2e: flaky at $head: exit 1 then 0: cold bundle timed out|the API key in apps/backend/.env, kept at the owner's word" \
  "$(jq -r '[.audit.blockers_line, .audit.weigh_line, .audit.stays_line] | join("|")' <<<"$out")"

# A fenced example is no entry, as everywhere the gate reads.
record audit-pr-7 '## Audit' '```' 'Blocker: an example' '```'
out=$(summary)
check "an audit that recorded nothing renders none on each line" 'none|none|none' \
  "$(jq -r '[.audit.blockers_line, .audit.weigh_line, .audit.stays_line] | join("|")' <<<"$out")"
check "and empty lists" '[[],[],[]]' "$(jq -c '[.audit.blockers, .audit.weigh, .audit.stays]' <<<"$out")"

record 9 '## Audit' 'Blocker: not an audit'
check "any other run's summary answers audit null" null "$(summary | jq -c .audit)"

finish
