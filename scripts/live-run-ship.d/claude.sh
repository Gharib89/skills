#!/usr/bin/env bash
# live-run-ship: the claude sessions a live path runs. Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2154 # variables the sourcing script sets and reads
# The run's Run file, under the XDG_STATE_HOME the driver points into $tmp; nothing where none was written.
run_file_of() { find "$tmp/state" -path "*/ship-$issue/run.md" 2>/dev/null | head -n 1; }
# A claude JSON result's subtype, nothing where it has none or is not JSON.
subtype_of() { jq -r '.subtype? // empty' "$1" 2>/dev/null; }

# Becomes claude -p in the fixture copy <co>, under the wall-clock cap; every
# live claude launches through it, so each path runs one configuration. Run it
# in a subshell. -k: a claude that outlives SIGTERM by a minute is killed, and
# timeout then exits 137 instead of 124; a 137 before the cap is claude killed
# by another hand.
claude_exec() { # <co> <claude args...>
  cd "$1" && XDG_STATE_HOME=$tmp/state exec timeout -k 60 "$wall_cap" claude -p --model sonnet --permission-mode auto "${@:2}"
}

# One claude -p session in <co>: its JSON result to <co>.json, its stderr to
# <co>.err; returns claude's exit.
claude_run() { # <co> <claude args...>
  (claude_exec "$1" --output-format json "${@:2}") >"$1.json" 2>"$1.err"
}

# The no-issue path's records, added to <co>.host.json: the issue of each Run
# file the attempt wrote, and the comments on the one PR closing the issue
# (none where no single PR does).
no_issue_state() { # <co> [<closing pr>...]
  local issues comments='[]'
  # No state folder: Ship stopped before its first write, so no Run file.
  issues=$(if [ -d "$tmp/state" ]; then find "$tmp/state" -path '*/ship-*/run.md' -newer "$1.start"; fi | sed -E 's|.*/ship-([^/]+)/run\.md$|\1|' \
    | jq -Rs 'split("\n") | map(select(. != "") | tonumber? // .)') || unavailable "cannot read the no-issue run's Run files"
  if [ "$#" -eq 2 ]; then
    comments=$(gh api --paginate "repos/$repo/issues/$2/comments" --jq '[.[].body]' | jq -s 'add // []') \
      || unavailable "cannot read PR #$2's comments"
  fi
  jq --argjson i "$issues" --argjson c "$comments" '. + {run_issues: $i, pr_comments: $c}' "$1.host.json" > "$1.host.tmp" \
    && mv "$1.host.tmp" "$1.host.json" || unavailable "cannot write the no-issue run's host state"
}

# The stranger-thread path's two sessions: `/ship-run <n> --unattended` to the
# merge gate, then one line comment on the PR whose body closes the issue,
# posted as $stranger under that account's own token for that call alone (never
# `gh auth switch`), then `/ship-run <n> --rework`, attended as a rework is. The
# PR's head before and after the rework goes to <co>.stranger.json, and
# <co>.json becomes the rework's result with both sessions' cost, turns,
# subagents and modelUsage summed. A first run that leaves no closing PR runs no
# rework, and says so in <failed-file>. Returns the failing session's exit, as
# claude_run does.
stranger_run() { # <co> <budget> <failed-file>
  local co=$1 rc prs pr before after file line
  claude_run "$co" --max-budget-usd "$2" "/ship-run $issue --unattended" || return
  prs=$(open_prs) && pr=$(closing_prs "$prs") || unavailable "cannot read the open PRs"
  pr=$(head -n 1 <<<"$pr")
  if [ -z "$pr" ]; then
    echo "setup: the first run left no PR closing #$issue, so no rework ran" >> "$3"
    echo '{"head_before": null, "head_after": null}' > "$co.stranger.json"
    return 0
  fi
  before=$(gh api "repos/$repo/pulls/$pr" --jq .head.sha) || unavailable "cannot read PR #$pr"
  # The first hunk's first right-side line, where GitHub takes a line comment
  # unless the hunk only deletes; a refused post is `unavailable` below.
  IFS=$'\t' read -r file line < <(gh api "repos/$repo/pulls/$pr/files" \
    --jq '[.[] | select(.patch != null)][0] | [.filename, (.patch | capture("^@@ -[0-9,]+ \\+(?<l>[0-9]+)").l)] | @tsv')
  [ -n "${line:-}" ] || unavailable "cannot read PR #$pr's diff"
  GH_TOKEN=$stranger_token gh api "repos/$repo/pulls/$pr/comments" \
    -f body='Please rename `sub` to `subtract` in calc.sh and test.sh.' \
    -f commit_id="$before" -f path="$file" -F line="$line" -f side=RIGHT >/dev/null \
    || unavailable "cannot post the stranger's review thread on PR #$pr"
  mv "$co.json" "$co.first.json"
  claude_run "$co" --max-budget-usd "$2" "/ship-run $issue --rework"; rc=$?
  after=$(gh api "repos/$repo/pulls/$pr" --jq .head.sha) || unavailable "cannot read PR #$pr"
  jq -n --arg b "$before" --arg a "$after" '{head_before: $b, head_after: $a}' > "$co.stranger.json"
  # Left as the rework's own result where it is not JSON, so the driver reads that.
  jq -s 'def total(f): [.[] | f] | if all(type == "number") then add else null end;
    select(length == 2) | .[1] + {total_cost_usd: total(.total_cost_usd), num_turns: total(.num_turns),
      subagent_stats: {spawned: total(.subagent_stats.spawned)},
      modelUsage: (if all(.[]; (.modelUsage | type) == "object")
        then (.[0].modelUsage | with_entries(.key |= "first " + .)) + (.[1].modelUsage | with_entries(.key |= "rework " + .))
        else null end)}' "$co.first.json" "$co.json" > "$co.both.json" 2>/dev/null \
    && [ -s "$co.both.json" ] && mv "$co.both.json" "$co.json"
  return "$rc"
}

# One user message into a stream-json claude's input, on fd <fd>.
say() { # <fd> <text>
  jq -cn --arg t "$2" '{type: "user", message: {role: "user", content: $t}}' 1>&"$1" 2>/dev/null
}

# The compaction path's one claude process, compacting in-process as a cloud
# fire's auto-compaction does: a `claude --resume` drops the invoked skill and
# its hooks (#1536). Fed over stream-json: `/ship-run <n> --unattended`, an
# interrupt once the run has taken $cut_turns tool-calling turns of its own
# (--max-turns would end the whole process), `/compact`, then "Continue the
# run.". The stream goes to <co>.stream; <co>.json is the last result with
# num_turns summed, since cost, modelUsage and subagent_stats are already the
# process's totals (measured 2026-12-03). A run that ends before the cut leaves
# <co>.ended. Returns 124 or 137 as claude_run does; else 0 only where the
# continued run answered without error and claude exited 0, so a process that
# died after `/compact` is not judged on `/compact`'s result. A budget cap hit at
# any stage ends the run with its result last. A failed `/compact` is unavailable.
compaction_run() { # <co> <budget> <failed-file>
  local co=$1 stage='run' turns=0 ids=" " line kind id rc in out pid run_file
  coproc CUT_RUN { claude_exec "$co" --input-format stream-json --output-format stream-json --verbose --max-budget-usd "$2" 2>"$co.err"; }
  pid=$CUT_RUN_PID
  # Copies, since bash closes CUT_RUN's once the process exits; the originals
  # are closed, or the open write end keeps claude from ever reading EOF.
  exec {out}<&"${CUT_RUN[0]}" {in}>&"${CUT_RUN[1]}"
  eval "exec ${CUT_RUN[0]}<&- ${CUT_RUN[1]}>&-"
  # A process that exits between a message and its write closes the pipe: the
  # write then fails instead of killing the driver, and the exit is read below.
  # Set after the launch, since claude would inherit an ignored SIGPIPE.
  trap '' PIPE
  say "$in" "/ship-run $issue --unattended"
  : > "$co.stream"
  while IFS= read -r line <&"$out"; do
    printf '%s\n' "$line" >> "$co.stream"
    kind=$(jq -r '.type? // empty' <<<"$line" 2>/dev/null)
    # A budget cap at whatever stage ends the run: claude's input is closed below.
    if [ "$kind" = result ] && [ "$(jq -r .subtype <<<"$line")" = error_max_budget_usd ]; then
      kind=capped stage='done'
    fi
    case $kind/$stage in
      assistant/run)
        # One API turn streams one message per content block, under one id; a subagent's carry its parent's tool id.
        id=$(jq -r 'select(.parent_tool_use_id == null and any(.message.content[]?; .type == "tool_use")) | .message.id' <<<"$line")
        [ -z "$id" ] || [[ $ids == *" $id "* ]] || { ids+="$id " turns=$((turns + 1)); }
        if [ "$turns" -ge "$cut_turns" ]; then
          printf '%s\n' '{"type":"control_request","request_id":"cut","request":{"subtype":"interrupt"}}' 1>&"$in" 2>/dev/null
          stage='cut'
        fi ;;
      result/run) [ "$(jq -r .is_error <<<"$line")" = true ] || touch "$co.ended"; stage='done' ;;
      result/cut)
        # A cut before the Run file, or after phase 9 opened (its start time stamped), compacts nothing mid-run.
        run_file=$(run_file_of)
        if [ -z "$run_file" ] || grep -qE '^- \[[ x]\] 9 · .*\([0-9]{2}:[0-9]{2}→' "$run_file"; then
          echo "cut: turn $cut_turns landed outside phases 0 to 8" >> "$3"
        fi
        say "$in" /compact; stage='compact' ;;
      result/compact)
        [ "$(jq -r .is_error <<<"$line")" != true ] || { tail -n 40 "$co.err" >&2; unavailable "claude /compact failed"; }
        say "$in" "Continue the run."; stage='continue' ;;
      result/continue) stage='done' ;;
    esac
    [ "$stage" != 'done' ] || { exec {in}>&-; stage='closed'; }
  done
  exec {out}<&-
  [ "$stage" = 'closed' ] || exec {in}>&-
  wait "$pid"; rc=$?
  trap - PIPE
  jq -cs '[.[] | select(.type? == "result")] | select(length > 0)
    | .[-1] + {num_turns: (map(.num_turns) | if all(type == "number") then add else null end)}' "$co.stream" > "$co.json" 2>/dev/null
  case $rc in
    124|137) return "$rc" ;;
    0) [ "$stage" = 'closed' ] && [ -s "$co.json" ] && [ "$(jq -r .is_error "$co.json")" != true ] ;;
    *) return 1 ;;
  esac
}
