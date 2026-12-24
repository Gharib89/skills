#!/usr/bin/env bash
# live-run-ship: one live attempt of a path. Sourced by ../live-run-ship.sh, run in a worker of its own (pool.sh).
# shellcheck disable=SC2034,SC2154 # variables the sourcing script sets and reads
# One Ship run of <path> on a new issue and a fresh copy of the fixture, judged,
# then reset. Appends its record to $tmp/runs; returns 0 pass, 1 fail.
attempt() { # <happy|ambiguous|defect|red|merge-policy|compaction|stranger-thread|no-issue|audit> <attempt>
  local budget co=$tmp/$1-$2 failed=$tmp/failed-$1-$2 rc start wall pr="" flag="" reply run_file assignees prs mine branches state n b nums closing transcript="" ended=false ready
  budget=$(budget_of "$1")
  cp -a "$base" "$co" || unavailable "cannot copy the fixture clone"
  case $1 in
    happy) file_issue "$1" "$2" "$happy_title" "$happy_body" ;;
    ambiguous) file_issue "$1" "$2" "$ambiguous_title" "$ambiguous_body"; flag=--ambiguous ;;
    defect) file_issue "$1" "$2" "$defect_title" "$defect_body"; flag=--defect ;;
    red) file_issue "$1" "$2" "$red_title" "$red_body"; flag=--red ;;
    merge-policy|compaction|stranger-thread|audit) file_issue "$1" "$2" "$happy_title" "$happy_body"; flag=--$1 ;;
    no-issue)
      ready=$(ready_issues) || unavailable "cannot list the ready issues on $repo"
      [ -z "$ready" ] || unavailable "an open unassigned ready-for-agent issue would be selected first: #$(head -n 1 <<<"$ready")"
      file_issue "$1" "$2" "$happy_title" "$happy_body"; flag=--$1 ;;
  esac

  start=$(date +%s)
  : > "$failed"
  : > "$co.start" # every Run file newer than this one is this attempt's
  case $1 in
    merge-policy) agent_run "$co" "$budget" "/ship-run $issue" ;;
    no-issue) agent_run "$co" "$budget" "/ship-run --unattended" ;;
    compaction) compaction_run "$co" "$budget" "$failed" ;;
    stranger-thread) stranger_run "$co" "$budget" "$failed" ;;
    audit) audit_run "$co" "$budget" ;;
    *) agent_run "$co" "$budget" "/ship-run $issue --unattended" ;;
  esac
  rc=$?
  if [ -e "$co.ended" ]; then
    echo "cut: the run ended or paused before turn $cut_turns" >> "$failed"
    ended=true
  elif [ "$1" = compaction ] && [ "$rc" -eq 0 ]; then
    transcript=$(find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" -name "$(jq -r .session_id "$co.json").jsonl" 2>/dev/null | head -n 1)
  fi
  wall=$(( $(date +%s) - start ))
  if [ "$ended" = true ]; then
    :
  elif [ "$rc" -eq 124 ] || { [ "$rc" -eq 137 ] && [ "$wall" -ge "$wall_cap" ]; }; then
    echo "cap: wall clock $wall_cap s" >> "$failed"
  elif [ "$rc" -ne 0 ] && [ "$(subtype_of "$co.json")" = error_max_budget_usd ]; then
    echo "cap: budget \$$budget" >> "$failed"
  elif [ "$rc" -ne 0 ]; then
    # Any other nonzero exit is the runtime failing (auth, quota, API, a Codex turn.failed), not Ship stopping.
    tail -n 40 "$co.err" >&2; unavailable "$runtime_cmd failed"
  else
    # An exit 0 with no reply string (no output, cut short, not JSON) is a failed
    # read; an empty string is what Ship said, and the checks judge it.
    reply=$(jq -er '.result | strings' "$co.json" 2>/dev/null) \
      || { head -c 2000 "$co.json" >&2; tail -n 40 "$co.err" >&2; unavailable "$runtime_cmd output unreadable"; }
    # The Run file sits under XDG_STATE_HOME, which this script pointed into $tmp.
    run_file=$(run_file_of)
    assignees=$(gh api "repos/$repo/issues/$issue" --jq '[.assignees[].login]') || unavailable "cannot read issue #$issue"
    prs=$(open_prs) || unavailable "cannot list PRs"
    mine=$(run_prs "$prs") || unavailable "cannot read the open PRs"
    branches=$(run_branches) || unavailable "cannot read the branches"
    # The stranger-thread path adds the PR's head around its rework.
    jq -n --argjson a "$assignees" --argjson p "$prs" --arg b "$branches" \
      --arg r "$reply" --slurpfile x <(cat "$co.extra.json" 2>/dev/null || echo '{}') \
      '{assignees: $a, open_prs: [$p[] | {number, body}], branches: ($b | split("\n") | map(select(. != ""))),
        reply: $r} + $x[0]' > "$co.host.json"
    [ -n "$pr" ] || pr=$(head -n 1 <<<"$mine" | cut -d ' ' -f 1)
    # The outline's files are read at the head of the one PR whose body closes
    # the issue, the body the checks judge, not in this repo or at seed.
    nums=$(closing_prs "$prs") || unavailable "cannot read the open PRs"
    read -ra closing <<<"$(tr '\n' ' ' <<<"$nums")"
    if [ "${#closing[@]}" -eq 1 ]; then
      { git -C "$co" fetch -q origin "pull/${closing[0]}/head" && git -C "$co" worktree add -q --detach "$co.head" FETCH_HEAD; } \
        >/dev/null 2>&1 || unavailable "cannot check out PR #${closing[0]}'s head"
    fi
    [ "$1" != no-issue ] || no_issue_state "$co" "${closing[@]}"
    TRANSCRIPT=$transcript PR_ROOT=${closing[0]:+$co.head} PR_TEMPLATE=$co/.github/pull_request_template.md \
      SHIP_HOST=github SHIP_REPO_SLUG=$repo \
      "$here/live-run-checks.sh" ${flag:+"$flag"} "${run_file:-$tmp/no-run-file}" "$co.host.json" "$issue" >> "$failed"
    [ $? -le 1 ] || unavailable "live-run-checks.sh failed as tooling"
  fi

  # Reset, then read the fixture back: a read that fails leaves cleanup unproven.
  reset_host
  if state=$(gh api "repos/$repo/issues/$issue" --jq .state) && prs=$(open_prs) && mine=$(run_prs "$prs") \
    && branches=$(run_branches); then
    { [ "$state" = closed ] || echo "cleanup: left issue #$issue open"
      while read -r n _; do [ -z "$n" ] || echo "cleanup: left PR #$n open"; done <<<"$mine"
      for b in $branches; do echo "cleanup: left branch $b"; done
    } >> "$failed"
  else
    echo "cleanup: unverified, a fixture read failed" >> "$failed"
  fi
  # A main reset_host could not put back is tried once more.
  reset_main || echo "cleanup: main not put back on the seed" >> "$failed"

  record "$1" "$2" "$failed" "$issue" "${pr:-null}" "$wall" "$co.json"
  issue="" mark="" run_heads="" run_key=""
  [ ! -s "$failed" ]
}
