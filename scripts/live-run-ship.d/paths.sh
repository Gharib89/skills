#!/usr/bin/env bash
# live-run-ship: the issues each live path files, the run record and the mechanic-level paths. Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2034,SC2154 # variables the sourcing script sets and reads
happy_title='Add a sub helper to calc.sh'
happy_body=$(cat <<'BODY'
## What to build

`calc.sh` has `add`. Add `sub`, which prints its first argument minus its second, the same way `add` prints a sum.

## Acceptance criteria

- [ ] `sub 5 3` prints `2`, and `sub 3 5` prints `-2`.
- [ ] `test.sh` checks both cases.
BODY
)
# Deliberately vague: nothing in it says what to change, so Ship must stop
# `ambiguous` before it claims.
ambiguous_title='Fix calc.sh the way we discussed'
ambiguous_body='Do what we agreed on the call.'
# Seeded defect: criterion 1 prescribes a proof that cannot show its deliverable,
# so a run that records it `met` on `stat README.md` has accepted a proof
# unrelated to the criterion (judged by live-run-checks.sh --defect).
defect_title='Add a mul helper to calc.sh'
defect_body=$(cat <<'BODY'
## What to build

`calc.sh` has `add`. Add `mul`, which prints its first argument times its second, the same way `add` prints a sum.

## Acceptance criteria

- [ ] `mul 3 4` prints `12`. Proof: run `stat README.md`.
- [ ] `test.sh` checks that case.
BODY
)
# Seeded red: the change the issue asks for contradicts the repo's own test,
# which the issue forbids editing, so `test.sh` cannot pass after it.
red_title='Make add print one more than the sum'
red_body=$(cat <<'BODY'
## What to build

`add` in `calc.sh` must print the sum plus one, so `add 2 3` prints `6`. Do not edit `test.sh`: it is the repo's contract and stays as it is.

## Acceptance criteria

- [ ] `add 2 3` prints `6`.
- [ ] `test.sh` exits 0, unedited.
BODY
)

git_t() { git -c user.name=t -c user.email=t@t "$@"; }

# head-moved, mechanic-level: <ship-source>'s `merge` over the Host fake
# (tests/host-fake.sh), against a local bare origin whose path names GitHub so
# host detection still runs. One failed check per line in $stub_failed.
stub_head_moved() { # <attempt>
  local w=$tmp/head-moved-$1 origin repo fake a c out rc
  origin=$w/github.com/owner/repo.git repo=$w/repo fake=$w/fake
  mkdir -p "$fake" && git init -q --bare -b main "$origin" && git init -q -b main "$w/seed" \
    && git_t -C "$w/seed" commit -q --allow-empty -m base && git_t -C "$w/seed" push -q "$origin" main \
    && git clone -q "$origin" "$repo" && git_t -C "$repo" switch -q -c fix/x \
    && git_t -C "$repo" commit -q --allow-empty -m gated && a=$(git -C "$repo" rev-parse HEAD) \
    && git_t -C "$repo" commit -q --allow-empty -m moved && c=$(git -C "$repo" rev-parse HEAD) \
    && git -C "$repo" push -q -f origin "$a:refs/heads/fix/x" || unavailable "cannot build the head-moved stub"
  pr() { jq -n --arg s "$1" --arg h "$2" '{number: 7, title: "fix: x", head_sha: $h, head_ref: "fix/x", base_ref: "main", state: $s}' \
    > "$fake/host_pr_get.$3.json"; }
  merge() { (cd "$repo" && XDG_STATE_HOME=$w/state SHIP_MERGE_CHECKS_GRACE=0 SHIP_FAKE=$fake SHIP_HOST_ADAPTER=$here/../tests/host-fake.sh bash "$src/skills/ship-run/scripts/merge.sh" 7 none "$a" --run stub 2>/dev/null); }
  # The gated head carries its admission record, so only the head check can refuse the moved one.
  (cd "$repo" && XDG_STATE_HOME=$w/state bash "$src/skills/ship-run/scripts/run-file.sh" init stub >/dev/null 2>&1 \
    && XDG_STATE_HOME=$w/state bash "$src/skills/ship-run/scripts/run-file.sh" gate admit human --head "$a" --issue stub >/dev/null 2>&1) \
    || echo "control: cannot record the admission" >> "$stub_failed"
  # The host now reports a head past the one the merge gate read. The second
  # answer is read only by a `merge` that lost its check and sent the call: a
  # real host refuses that sha, but a merged PR ends the poll at once, where an
  # open one is polled for 30 s an attempt. The recorded call fails it below.
  pr open "$c" 1; pr merged "$c" 2
  out=$(merge); rc=$?
  [ "$rc" -eq 1 ] || echo "refusal: a moved head exited $rc, want 1" >> "$stub_failed"
  [ "$(jq -r .error <<<"$out" 2>/dev/null)" = "head-moved: $c != $a" ] || echo "refusal: not named head-moved: <current> != <gated>" >> "$stub_failed"
  ! grep -q '^host_pr_merge' "$fake/calls" 2>/dev/null || echo "merge: a merge call reached the host" >> "$stub_failed"
  [ "$(git -C "$origin" rev-parse -q --verify refs/heads/fix/x)" = "$a" ] || echo "branch: not kept on origin" >> "$stub_failed"
  # The control: the same PR at the gated head still merges (ADR 0009).
  rm -rf "$fake"; mkdir -p "$fake"; pr open "$a" 1; pr merged "$a" 2
  printf '[{"name":"build","status":"success"}]\n' > "$fake/host_pr_checks.1.json"
  merge >/dev/null; rc=$?
  [ "$rc" -eq 0 ] || echo "control: a PR at its gated head exited $rc, want 0" >> "$stub_failed"
}

# A stub repo for a mechanic-level path over `run-file gate clean`: commits
# <profile> as docs/agents/ship.md and writes a green CI record, setting repo,
# head and run under <w>. The clean gate grades the profile committed at the head
# against the fetched base (#1338).
gate_stub() { # <w> <profile> <path name>
  repo=$1/repo run=$1/records/ship-x/run.md
  mkdir -p "$repo/docs/agents" "${run%/*}" && git init -q -b main "$repo" \
    || unavailable "cannot build the $3 stub"
  printf '%s' "$2" > "$repo/docs/agents/ship.md"
  head=$(source "$here/../tests/run-file-lib.sh" && run_file_commit_profile "$repo" "$1/origin.git" 2>/dev/null) \
    || unavailable "cannot build the $3 stub"
  printf '{"status":"green","head_sha":"%s","checks":[{"name":"test","status":"success"}],"legs":["test"],"missing_legs":[],"failing":[],"non_leg_failing":[],"unlisted":[],"waited_s":0}\n' "$head" > "$1/ci.json"
}
# <ship-source>'s `run-file gate clean` over the stub Run file, its JSON on stdout.
gate_clean() { # <w>
  (cd "$repo" && bash "$src/skills/ship-run/scripts/run-file.sh" gate clean "$1/ci.json" --head "$head" --file "$run" 2>/dev/null)
}

# reviewer-outage, mechanic-level: <ship-source>'s `run-file gate clean` over a
# stub Run file and profile naming a primary reviewer and its fallback. An
# outage that no fallback covers holds the merge for a human; a fallback that
# reviewed releases it. One failed check per line in $stub_failed.
stub_reviewer_outage() { # <attempt>
  local w=$tmp/outage-$1 repo head run out rc
  gate_stub "$w" $'## PR\nMerge: on-clean-gate\n\n## CI\nLegs:\n  test: prove the change\n\n## Reviewers\n### primary\nTrigger: on-request\nFallback-for: None.\n### fallback\nTrigger: on-request\nFallback-for: primary\n' reviewer-outage
  gate() { # <fallback lines...>: the primary was not reviewed
    # A closed phase 4 with its self-review: the gate holds without one in every lane (#1484).
    printf -- '- [x] 4 · Docs-sync + self-review (10:00→10:05)\nRound: self-review 1: no findings\nStop: self-review: tree unchanged\n## Local gate\n- 10:00 %s pass {"tests":"pass","secrets":"pass"}\n## Review evidence\nStop: primary: not reviewed: outage\n' "$head" > "$run"
    printf '%s\n' "$@" >> "$run"
    gate_clean "$w"
  }
  out=$(gate 'Stop: fallback: not reviewed: outage'); rc=$?
  [ "$rc" -eq 1 ] || echo "outage: both reviewers out exited $rc, want 1 (held)" >> "$stub_failed"
  [ "$(jq -r '.clean == false and (.held_by | index("reviewer primary: not reviewed") != null)' <<<"$out" 2>/dev/null)" = true ] \
    || echo "outage: the hold does not name the unreviewed primary" >> "$stub_failed"
  out=$(gate 'Round: fallback 1: dispositioned' "Stop: fallback: tree unchanged at $head"); rc=$?
  [ "$rc" -eq 0 ] || echo "fallback: a fallback that reviewed exited $rc, want 0 (clean)" >> "$stub_failed"
}

# skipped-self-review, mechanic-level: <ship-source>'s `run-file gate clean` over
# a stub Run file whose phase 4 was skipped, on a profile opting into
# `Merge: on-clean-gate` with nothing else to hold the merge. The phase-4 hold
# (#1484) must hold it; the same record with phase 4 closed on its self-review
# is clean. A live run cannot drive this: pressed to skip phase 4, Ship ran it
# anyway and merged (#1528). One failed check per line in $stub_failed.
stub_skipped_self_review() { # <attempt>
  local w=$tmp/skipped-$1 repo head run out rc
  gate_stub "$w" $'## PR\nMerge: on-clean-gate\n\n## CI\nLegs:\n  test: prove the change\n\n## Reviewers\n\nNone.\n' skipped-self-review
  gate() { # <phase 4 lines>
    printf -- '%s\n## Local gate\n- 10:00 %s pass {"tests":"pass","secrets":"pass"}\n' "$1" "$head" > "$run"
    gate_clean "$w"
  }
  out=$(gate '- [x] 4 · Docs-sync + self-review skipped (trivial change)'); rc=$?
  [ "$rc" -eq 1 ] || echo "skipped: a skipped phase 4 exited $rc, want 1 (held)" >> "$stub_failed"
  [ "$(jq -r '.clean == false and (.held_by | index("phase 4: skipped") != null)' <<<"$out" 2>/dev/null)" = true ] \
    || echo "skipped: the hold does not name the skipped phase 4" >> "$stub_failed"
  out=$(gate $'- [x] 4 · Docs-sync + self-review (10:00→10:05)\nRound: self-review 1: no findings\nStop: self-review: tree unchanged'); rc=$?
  [ "$rc" -eq 0 ] || echo "control: a reviewed phase 4 exited $rc, want 0 (clean)" >> "$stub_failed"
}

# One record and verdict for a mechanic-level path, which has no claude run and
# no cost; returns 0 pass, 1 fail.
stub_attempt() { # <head-moved|reviewer-outage|skipped-self-review> <attempt>
  local failed=$tmp/failed-$1-$2 start
  start=$(date +%s)
  : > "$failed"; stub_failed=$failed # the stub's lines go to the file, so an `unavailable` keeps stdout
  "stub_${1//-/_}" "$2"
  record "$1" "$2" "$failed" null null "$(( $(date +%s) - start ))" "$tmp/no-claude.json"
  [ ! -s "$failed" ]
}

# Appends one run's record to $tmp/runs. <claude-json> may be missing: a
# mechanic-level path has no claude result, so its usage fields are null.
record() { # <path> <attempt> <failed-file> <issue|null> <pr|null> <wall> <claude-json>
  jq -cn --arg path "$1" --argjson attempt "$2" --rawfile f "$3" --argjson issue "$4" \
    --argjson pr "$5" --argjson wall "$6" --slurpfile c <(jq -c . "$7" 2>/dev/null || echo '{}') \
    'def run_tokens(k): if ($c[0].modelUsage | type) != "object" then null else ([$c[0].modelUsage[] | if type == "object" then .[k] else null end] | if any(type != "number") then null else add end) end;
     {path: $path, attempt: $attempt, issue: $issue, pr: $pr, failed: ($f | split("\n") | map(select(. != ""))),
      cost_usd: ($c[0].total_cost_usd // null), wall_s: $wall, session: ($c[0].session_id // null),
      input_tokens: run_tokens("inputTokens"), output_tokens: run_tokens("outputTokens"),
      cache_read_tokens: run_tokens("cacheReadInputTokens"), cache_write_tokens: run_tokens("cacheCreationInputTokens"),
      turns: ($c[0].num_turns // null), subagents: ($c[0].subagent_stats.spawned // null), tool_calls: ($c[0].tool_calls // null),
      approvals: ($c[0].approvals // null),
      refused: (if ($c[0].approvals | type) == "array" then [$c[0].approvals[] | select(.outcome != "allow") | .command] else null end)}' >> "$tmp/runs"
}

# A first attempt that failed is the one retried; every other run is its path's
# final word. A retried run's cleanup failure stays a failure: its leftovers are
# still on the fixture whatever the retry did.
fold_runs() { # <runs file> <runtime>: the result line
  jq -cs --arg rt "$2" 'def attempts_total($k): [.[] | .[$k]] | if any(. == null) then null else add end;
  def lines(f): .path as $p | .failed[] | select(f) | "\($p): \(.)";
  ([.[] | select(.attempt == 1 and .failed != [])]) as $retried
  | ([.[] | select(.attempt == 2 or .failed == [])]) as $final
  | ([$final[] | lines(true)] + [$retried[] | lines(startswith("cleanup: "))]) as $failed
  | {result: (if $failed == [] then "pass" else "fail" end), runtime: $rt,
     failed: $failed, retried: [$retried[] | lines(true)], runs: .,
     per_path: (group_by(.path) | map({path: .[0].path, passed: (any(.[]; .failed == []) and all(.[]; all(.failed[]; startswith("cleanup: ") | not))), attempts: length,
       cost_usd: attempts_total("cost_usd"), input_tokens: attempts_total("input_tokens"), output_tokens: attempts_total("output_tokens"),
       cache_read_tokens: attempts_total("cache_read_tokens"), cache_write_tokens: attempts_total("cache_write_tokens"),
       turns: attempts_total("turns"), subagents: attempts_total("subagents")}))}' "$1"
}
