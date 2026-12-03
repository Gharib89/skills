#!/usr/bin/env bash
# Fixtures for the scripts/live-run-checks.sh tests: a Run file at the merge
# gate, host state, a gh that fails quietly and the PR template. Sourced, never run.
# shellcheck disable=SC2034 # read by the test files that source this one
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# check-pr-body.sh reads `Closes #N` titles through `gh`, as evidence only; a
# `gh` that fails quietly keeps this file off the host.
mkdir "$T/nogh"
printf '#!/bin/sh\nexit 127\n' > "$T/nogh/gh"
chmod +x "$T/nogh/gh"
export PATH="$T/nogh:$PATH"

export PR_TEMPLATE=$T/template.md
printf 'Closes #\n\n## Why\n\n## Attribution\n' > "$PR_TEMPLATE"

# A Run file at the merge gate: every phase before it closed or skipped.
good_run() {
  cat <<'RUN'
# ship run · 7

- [x] 0 · Isolate: preflight (10:00→10:01)
- [x] 1 · Understand: claim (10:01→10:02)
- [x] 2 · Implement: classify (10:02→10:05)
- [x] 3 · Verify: none skipped (no verification applies)
- [x] 4 · Docs-sync + self-review: review (10:05→10:09)
- [x] 5 · Local gate: gate (10:09→10:10)
- [x] 6 · Open PR: open (10:10→10:11)
- [x] 7 · Reviewers: none skipped (no reviewer)
- [x] 8 · CI: ci (10:11→10:11)
- [ ] 9 · Merge gate: summary in_progress (10:11→)
RUN
}
good_body='Closes #7\n\n## Why\n\nBecause.\n\n## Attribution\n\nfooter\n'
# <assignees json> <bodies...>: a host-state file, one open PR per body.
host_of() {
  local a=$1 f; shift
  f=$(mktemp "$T/host.XXXXXX")
  printf '%s\n' "$@" | jq -Rn --argjson a "$a" \
    '{assignees: $a, open_prs: [inputs | {number: 1, body: (. | gsub("\\\\n"; "\n"))}]}' > "$f"
  printf '%s' "$f"
}
# <run text> <host file>: the script's stdout, then its exit code on the last line.
verdict() {
  printf '%s\n' "$1" > "$T/run.md"
  bash scripts/live-run-checks.sh "$T/run.md" "$2" 7 2>/dev/null
  printf 'rc=%s\n' "$?"
}

host_ok=$(host_of '["agent"]' "$good_body")
