#!/usr/bin/env bash
# #1458: a subagent call past the run's time limit is stopped and dispatched once
# more. Each stop is a `Cut: <label>: <outcome>` line under the Run file's
# `## Subagents`, written by `run-file note`. A cut call that came back on its
# retry holds nothing; a review agent stopped twice, `did not complete`, holds
# `gate clean`, and `gate summary` names it as a review that did not complete,
# never as a pass. Driven at run-file.sh over the Host fake in a throwaway
# checkout whose origin names GitHub.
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
Merge: on-clean-gate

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
jq -n --arg h "$head" '{number: 7, title: "feat: x", head_sha: $h, head_ref: "feat/x-9", base_ref: "main", state: "open"}' \
  > "$SHIP_FAKE/host_pr_get.1.json"
echo "[]" > "$SHIP_FAKE/host_issue_blockers_open.1.json"
jq -n '{number: 9, title: "t", body: "no criteria", state: "open", is_pr: false, labels: [], assignees: [], created_at: "2026-01-01T00:00:00Z", url: "u"}' \
  > "$SHIP_FAKE/host_issue_get.1.json"

rf=$work/records/ship-9/run.md
# run_file: a settled Run file for issue #9, clean before any cut is recorded.
run_file() {
  rm -rf "$work/records"; mkdir -p "$work/records/ship-9"
  # A closed phase 4 with its self-review: the clean gate holds without one (#1484).
  printf '%s\n' '- [x] 4 · Docs-sync + self-review (10:00→10:05)' 'Round: self-review 1: no findings' 'Stop: self-review: tree unchanged' \
    '## Local gate' "- 00:00 $head pass {\"secrets\":\"pass\"}" \
    '## Review evidence' 'Round: primary 1: all dispositioned' "Stop: primary: tree unchanged at $head" > "$rf"
  cp "$work/ci.json" "$work/records/ship-9/ci-wait.json"
}
note() { bash "$m" note Subagents "$1" --file "$rf" >/dev/null; }
clean() { (cd "$repo" && bash "$m" gate clean "$work/ci.json" --head "$head" --file "$rf" 2>/dev/null) | jq -c '[.clean, .held_by]'; }
held_line() { (cd "$repo" && bash "$m" gate summary 7 --file "$rf" 2>/dev/null) | jq -r .clean_gate_held_by_line; }

run_file
check 'no cut: clean' '[true,[]]' "$(clean)"

note 'Cut: self-review 2 standards: retried'
check 'the note lands under ## Subagents' '## Subagents||Cut: self-review 2 standards: retried' \
  "$(sed -n '/^## Subagents/,$p' "$rf" | paste -sd'|')"
check 'a cut call that came back on its retry holds nothing' '[true,[]]' "$(clean)"

note 'Cut: self-review 2 standards: did not complete'
hold='review did not complete: self-review 2 standards, stopped twice at the subagent time limit'
check 'a review agent stopped twice holds the clean gate' "[false,[\"$hold\"]]" "$(clean)"
check_rc 'and gate clean exits 1' 1 "$(cd "$repo" && bash "$m" gate clean "$work/ci.json" --head "$head" --file "$rf" >/dev/null 2>&1; echo $?)"
check 'the merge gate names it as a review that did not complete' "$hold" "$(held_line)"

run_file
note 'Cut: self-review 1 spec: did not complete'
note 'Cut: local review: did not complete'
check 'each review cut twice is its own hold' \
  '[false,["review did not complete: self-review 1 spec, stopped twice at the subagent time limit","review did not complete: local review, stopped twice at the subagent time limit"]]' \
  "$(clean)"

# An implementation agent cut twice stopped the run instead: on a resumed run its
# line holds nothing, so the gate never calls it a review.
run_file
note 'Cut: execute: stopped the run'
check 'an implementation agent cut twice is never held as a review' '[true,[]]' "$(clean)"

# A fenced example is not evidence; nor is a label that only resembles the line.
run_file
printf '%s\n' '## Subagents' '```' 'Cut: example: did not complete' '```' 'Cuts: x: did not complete' \
  'Cut: x: did not complete, then came back' >> "$rf"
check 'a fenced, mislabelled or reworded line holds nothing' '[true,[]]' "$(clean)"

# Only `## Subagents` holds the record: a quoted line under another section is not a cut.
run_file
printf '%s\n' '## Design and plan' 'Cut: execute: did not complete' >> "$rf"
check 'a Cut line under another section holds nothing' '[true,[]]' "$(clean)"

finish
