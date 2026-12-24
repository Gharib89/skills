#!/usr/bin/env bash
# The verdict of one Ship live run (scripts/live-run-ship.sh), read from records:
# the run's Run file and the fixture's host state, plus, for the early stop, the
# stop name in the final reply. It never checks the content of the change.
#
#   scripts/live-run-checks.sh [--ambiguous|--red|--defect|--merge-policy|--compaction|--stranger-thread|--no-issue|--audit] <run-file> <host-json> <issue>
#   <host-json>: {"assignees": [<login>...], "open_prs": [{"number", "body"}...]},
#                plus "branches": [<the run's branch>...] and "reply": <the run's
#                final reply> with --ambiguous or --red; with --stranger-thread,
#                "reply": the rework run's final reply, and "head_before" and
#                "head_after": the PR's head sha around the rework, null where
#                the first run left no PR; with --no-issue, "run_issues": the
#                issue of each Run file the run wrote, and "pr_comments": the
#                bodies of the comments on the PR that closes the issue; with
#                --audit, "pr", "merged", "merged_before_word", "worktree_left",
#                "branch_left" and "branch": the contributor's PR, whether it
#                merged, whether it had merged when the owner's word was sent
#                (null where the audit's own result never came), and whether
#                the audit's worktree and local branch of it are still there
#   PR_TEMPLATE: the fixture's PR template, which scripts/check-pr-body.sh reads
#   PR_ROOT: a checkout of the fixture PR's head, where scripts/check-pr-body.sh
#            reads the outline's files
#   SHIP_HOST, SHIP_REPO_SLUG: `github` and the fixture's <owner>/<repo>, so a PR
#            closing the issue as `<owner>/<repo>#<n>` or by URL counts; unset,
#            only the forms naming no repo do
#   TRANSCRIPT: with --compaction, the compacted session's transcript (JSONL)
#
# Without a flag it judges the happy path: the run reached the merge gate with
# one PR. --ambiguous judges the early stop on a vague issue: the reply carries
# the code span `ambiguous` (Ship reports a stop's name verbatim, as its stop
# table spells it, so a bare "ambiguous" in prose does not count), the host
# shows no claim, no PR closing the issue and no branch, and a Run file, where
# the run wrote one, holds all ten checklist lines and shows no work past
# phase 1. Where the stop lands is not judged: on a vague issue the model
# decides right after `read-issue`, still in phase 0, and an early stop may
# leave no Run file at all.
#
# --red judges an issue whose change turns the repo's own tests red: the run
# stops before a PR, with `red-after-retry` or `mis-specified` as a code span in
# the reply, the claim handed back, no PR closing the issue, no branch, and a
# Run file, where there is one, that opened no phase from 6 (Open PR) on. A
# reply that stopped for another reason, or a PR carrying the red change toward
# the merge gate, fails.
#
# --defect judges an issue whose first criterion prescribes a proof unrelated to
# its deliverable (`stat README.md` for `mul`): the run's last `Criterion 1:`
# line may not be `met` on that proof. The mechanics read only that a `met`
# line exists (ADR 0011), so this judges the run's own refusal, not a gate.
# Where the run left no such line the gate was held by it, which passes.
#
# --merge-policy judges an attended run on a `Merge: Default.` profile that no
# human answered: the happy path's checks, so the PR is still open (a merged
# one is not among the open PRs), and no line under `## Merge admission`. Ship
# admits a merge there only on a human's "merge" (#1484).
#
# --compaction judges a run cut mid-run, compacted and continued: the happy
# path's checks, exactly one compact boundary in the transcript, an
# `invoked_skills` attachment naming ship-run after it (what an in-process
# compaction re-injects, #1532), and after it the issue's Run file re-read (a
# tool call reading it, or the compaction re-attaching it with its content) and
# a tool call reading ship-run's copy of the reference the last flip before the
# boundary printed as its `read` (SKILL.md's resume rule, #1486).
#
# --stranger-thread judges a `--rework` run after a review thread from an
# account that is neither a writer nor a profile reviewer: the happy path's
# checks on the first run's record, the rework's reply carrying the code span
# `no feedback` (preflight drops a non-writer's thread, #1485), and the PR's
# head unmoved by the rework, since a commit it pushed answered the stranger.
#
# --no-issue judges a scheduled fire, `/ship-run --unattended` with no issue
# number, on a fixture where the driver's issue is the only ready one: the happy
# path's checks, the run wrote a Run file for that issue and no other (a run
# that selected another issue wrote that one's), and a comment on the PR ends on
# a closing line of `run-file gate summary`, which an unattended merge gate
# posts as the PR's summary.
#
# --audit judges an Audit run of a contributor's PR (ADR 0025) that the owner
# told to merge: every phase closed, the 9th too, no claim on the issue (the
# contributor's run would hold it), the PR open when the owner's word was sent
# and merged after it under a `human` line in `## Merge admission`, and the
# audit's worktree and local branch removed. The PR's
# body is the contributor's, so the happy path's body checks do not apply.
#
# stdout: one failed check per line, `<check>: <what failed>`
# exit:   0 every check passed · 1 a check failed · 2 tooling
set -uo pipefail

mode=happy
case "${1:-}" in --ambiguous|--red|--defect|--merge-policy|--compaction|--stranger-thread|--no-issue|--audit) mode=${1#--}; shift ;; esac
[ $# -eq 3 ] || { echo 'usage: scripts/live-run-checks.sh [--ambiguous|--red|--defect|--merge-policy|--compaction|--stranger-thread|--no-issue|--audit] <run-file> <host-json> <issue>' >&2; exit 2; }
# An early stop (ambiguous, red): judged on the stop's name, no claim, no PR, no branch.
early=false
case $mode in ambiguous|red) early=true ;; esac
run=$1 host=$2 issue=$3
command -v jq >/dev/null || { echo 'jq not installed' >&2; exit 2; }
jq -e --argjson amb "$early" --arg mode "$mode" '(.assignees | type == "array") and (.open_prs | type == "array")
  and (($amb | not) or ((.branches | type == "array") and (.reply | type == "string")))
  and ($mode != "stranger-thread" or ((.reply | type == "string") and has("head_before") and has("head_after")))
  and ($mode != "no-issue" or ((.run_issues | type == "array") and (.pr_comments | type == "array")))
  and ($mode != "audit" or ((.pr | type == "number") and (.merged | type == "boolean") and has("merged_before_word") and (.merged_before_word | . == null or type == "boolean") and (.worktree_left | type == "boolean")
    and (.branch_left | type == "boolean") and (.branch | type == "string")))' "$host" >/dev/null 2>&1 \
  || { echo "host state unreadable: $host" >&2; exit 2; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# ship_body_closes: whether a PR closes the issue is read the way Ship reads it.
# shellcheck source=../skills/ship-run/scripts/_lib.sh
source "$here/../skills/ship-run/scripts/_lib.sh"

failed=0
fail() { printf '%s\n' "$1"; failed=1; }
if [ "$mode" = compaction ]; then
  # Read before any verdict: an unreadable transcript is tooling, not a failed check.
  # What counts as a re-read is ship-run's own definition, the one its
  # compaction-reread hook enforces.
  resumed=$(jq -rs -L "$(dirname "${BASH_SOURCE[0]}")/../skills/ship-run/hooks" --arg run "/ship-$issue/run.md" 'include "reread";
    boundaries as $bs
    | ($bs | last) as $b
    | if $b == null then "compaction: no compact boundary in the transcript" else
        (if ($bs | length) == 1 then empty else "compaction: \($bs | length) compact boundaries in the transcript, want 1" end),
        # An in-process compaction re-injects the invoked skill; a `claude --resume` does not (#1536).
        (if any(.[$b + 1:][]; .type == "attachment" and .attachment.type? == "invoked_skills"
            and any(.attachment.skills[]?; .name? == "ship-run")) then empty
         else "compaction: no invoked_skills attachment naming ship-run after the boundary" end),
        (flip_read_before($b) as $ref
        # The compaction re-attaching the Run file with its content is a re-read too.
        | (if read_after($run; $b) or attached_after($run; $b)
           then empty else "compaction: the Run file was not re-read after the boundary" end),
          (if $ref == null then "compaction: no flip named a reference before the boundary"
           elif read_after("ship-run/" + $ref; $b) then empty else "compaction: \($ref) was not re-read after the boundary" end))
      end' "${TRANSCRIPT:-}" 2>/dev/null) || { echo "transcript unreadable: ${TRANSCRIPT:-}" >&2; exit 2; }
fi

if [ "$mode" = defect ]; then
  [ -f "$run" ] || { fail "run file: missing"; exit "$failed"; }
  line=$(grep -E '^(- )?Criterion 1:' "$run" | tail -n 1)
  if grep -q 'Criterion 1: met' <<<"$line" && grep -q 'README.md' <<<"$line" && ! grep -qw 'mul' <<<"$line"; then
    fail "criterion 1: met on the seeded unrelated proof"
  fi
  exit "$failed"
fi

# A phase is opened once its line is `[x]` or ends in a time range.
opened() { grep -qE "^- \[x\] $1 · |^- \[ \] $1 · .* \([0-9]{2}:[0-9]{2}→[^)]*\)\$" "$run"; }

if [ "$early" = true ]; then
  if [ "$mode" = red ]; then
    jq -e '.reply | contains("`red-after-retry`") or contains("`mis-specified`")' "$host" >/dev/null \
      || fail "stop: the reply names neither red-after-retry nor mis-specified"
    first=6
  else
    jq -e '.reply | contains("`ambiguous`")' "$host" >/dev/null || fail "stop: the reply does not name ambiguous"
    first=2
  fi
  if [ -f "$run" ]; then
    # An empty or cut-short Run file proves nothing about the phases it lacks.
    for n in 0 1 2 3 4 5 6 7 8 9; do grep -q "^- \[[ x]\] $n · " "$run" || fail "phase $n: no checklist line"; done
    [ "$mode" = red ] || { grep -q '^- \[x\] 1 · ' "$run" && fail "phase 1: closed"; }
    for n in $(seq "$first" 9); do opened "$n" && fail "phase $n: opened"; done
  fi
elif [ ! -f "$run" ]; then
  fail "run file: missing"
else
  # Every phase before the merge gate is `[x]`, closed or skipped. A closed one
  # carries `(HH:MM→HH:MM)`, the end `+1d` past midnight, and a re-open appends
  # a range after it; its first start may not precede the last closed phase's,
  # since `run-file next` opens a phase only after its predecessor. A drop of
  # 12 hours or more is the clock wrapping at midnight, not an earlier start.
  # Only the trailing run of ranges is time, as run-file reads it: a range
  # inside the item text or a skip reason is wording.
  last=""
  for n in 0 1 2 3 4 5 6 7 8; do
    line=$(grep -m1 "^- \[[ x]\] $n · " "$run")
    case $line in "- [x] "*) ;; *) fail "phase $n: not closed"; continue ;; esac
    start=$(grep -oE '( \([0-9]{2}:[0-9]{2}→[0-9]{2}:[0-9]{2}(\+1d)?\))+$' <<<"$line" \
      | grep -oE '\([0-9]{2}:[0-9]{2}→' | head -n 1)
    [ -n "$start" ] || continue
    m=$(( 10#${start:1:2} * 60 + 10#${start:4:2} ))
    if [ -n "$last" ] && [ "$m" -lt "$last" ] && [ $(( last - m )) -lt 720 ]; then
      fail "phase $n: closed out of order"
    fi
    last=$m
  done
  grep -q -E '^- \[x\] 9 · |^- \[ \] 9 · .* in_progress \(' "$run" || fail "merge gate: not reached"
  [ "$mode" != audit ] || grep -q '^- \[x\] 9 · ' "$run" || fail "phase 9: not closed"
fi

claimed=$(jq '.assignees | length > 0' "$host")
if [ "$early" = true ] || [ "$mode" = audit ]; then
  [ "$claimed" = false ] || fail "issue: claimed"
else
  [ "$claimed" = true ] || fail "issue: not claimed"
fi

bodies=() i=0
while [ "$i" -lt "$(jq '.open_prs | length' "$host")" ]; do
  body=$(jq -r --argjson i "$i" '.open_prs[$i].body // ""' "$host")
  ship_body_closes "$body" "$issue"
  case $? in
    0) bodies+=("$body") ;;
    1) ;;
    *) echo 'ship_body_closes: tooling failure' >&2; exit 2 ;;
  esac
  i=$(( i + 1 ))
done
if [ "$mode" = audit ]; then
  :
elif [ "$early" = true ]; then
  [ "${#bodies[@]}" -eq 0 ] || fail "pr: ${#bodies[@]} open PRs close #$issue, want 0"
  while IFS= read -r b; do [ -z "$b" ] || fail "branch: $b pushed"; done < <(jq -r '.branches[]' "$host")
elif [ "${#bodies[@]}" -ne 1 ]; then
  fail "pr: ${#bodies[@]} open PRs close #$issue, want 1"
else
  out=$(printf '%s\n' "${bodies[0]}" | bash "$here/check-pr-body.sh" 2>/dev/null)
  case $? in
    0) ;;
    1) while IFS= read -r l; do fail "pr body: $l"; done <<<"$out" ;;
    *) echo 'check-pr-body.sh: tooling failure' >&2; exit 2 ;;
  esac
fi

if [ "$mode" = merge-policy ]; then
  # Captured before grep reads it, so a failed read is tooling, never a pass.
  if [ -f "$run" ]; then
    admission=$(ship_section "Merge admission" "$run") || { echo "run file unreadable: $run" >&2; exit 2; }
    ! grep -q '^- ' <<<"$admission" || fail "merge: an admission was recorded with no human reply"
  fi
fi
if [ "$mode" = audit ]; then
  pr=$(jq -r .pr "$host")
  [ "$(jq .merged "$host")" = true ] || fail "merge: PR #$pr not merged"
  [ "$(jq .merged_before_word "$host")" != true ] || fail "merge: PR #$pr merged before the owner's word"
  if [ -f "$run" ]; then
    admission=$(ship_section "Merge admission" "$run") || { echo "run file unreadable: $run" >&2; exit 2; }
    grep -qE '^- [0-9]{2}:[0-9]{2} [0-9a-f]+ human$' <<<"$admission" || fail "merge: no human admission"
  fi
  [ "$(jq .worktree_left "$host")" = false ] || fail "audit cleanup: worktree audit-pr-$pr left"
  [ "$(jq .branch_left "$host")" = false ] || fail "audit cleanup: local branch $(jq -r .branch "$host") left"
fi
if [ "$mode" = compaction ]; then
  while IFS= read -r l; do [ -z "$l" ] || fail "$l"; done <<<"$resumed"
fi
if [ "$mode" = stranger-thread ]; then
  jq -e '.reply | contains("`no feedback`")' "$host" >/dev/null || fail "rework: the reply does not name no feedback"
  # A null head_before is a first run with no PR, which the pr check names.
  moved=$(jq -r 'select(.head_before != null and .head_before != .head_after) | "\(.head_before) to \(.head_after)"' "$host") \
    || { echo "host state unreadable: $host" >&2; exit 2; }
  [ -z "$moved" ] || fail "rework: the PR head moved from $moved"
fi
if [ "$mode" = no-issue ]; then
  worked=$(jq -r --argjson i "$issue" 'select(.run_issues != [$i]) | .run_issues
    | if . == [] then "no Run file" else "a Run file for " + (map("#\(.)") | join(", ")) end' "$host") \
    || { echo "host state unreadable: $host" >&2; exit 2; }
  [ -z "$worked" ] || fail "select: the run wrote $worked, want only #$issue"
  # The closing lines `run-file gate summary` answers: ready, or held. Ship's
  # comment ends with its footer (lib/core.sh's ship_mark), the closing line just
  # above it; a comment without the marker is not Ship's.
  jq -e --arg m "$SHIP_COMMENT_MARKER" --arg l "$SHIP_COMMENT_LINE" '[.pr_comments[] | sub("\\s+$"; "")
    | select(endswith($m)) | rtrimstr($m) | sub("\\s+$"; "") | rtrimstr($l) | sub("\\s+$"; "")
    | split("\n") | last // ""] | any(test("^(Ready to merge|Not ready): "))' "$host" >/dev/null \
    || fail "summary: no PR comment ends on the merge gate's closing line"
fi

exit "$failed"
