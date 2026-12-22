#!/usr/bin/env bash
# live-run-ship: the claude and codex sessions a live path runs. Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2154 # variables the sourcing script sets and reads
# The run's Run file, under the XDG_STATE_HOME the driver points into $tmp, keyed
# by run_key where the path set one (the audit's); nothing where none was written.
run_file_of() { find "$tmp/state" -path "*/ship-${run_key:-$issue}/run.md" 2>/dev/null | head -n 1; }
# A claude JSON result's subtype, nothing where it has none or is not JSON.
subtype_of() { jq -r '.subtype? // empty' "$1" 2>/dev/null; }

# Becomes claude -p in the fixture copy <co>, under the wall-clock cap; every
# live claude launches through it, so each path runs one configuration. Run it
# in a subshell. -k: a claude that outlives SIGTERM by a minute is killed, and
# timeout then exits 137 instead of 124; a 137 before the cap is claude killed
# by another hand.
claude_exec() { # <co> <claude args...>
  # CODEX_THREAD_ID and CODEX_CI unset: ship's runtime detection refuses a
  # process carrying both runtimes' markers, and the driver may run inside Codex.
  # CLAUDE_CODE_TASK_LIST_ID unset: the child would write its tasks to the parent's list.
  cd "$1" && XDG_STATE_HOME=$tmp/state exec env -u CODEX_THREAD_ID -u CODEX_CI -u CLAUDE_CODE_TASK_LIST_ID \
    timeout -k 60 "$wall_cap" claude -p --model sonnet --permission-mode auto "${@:2}"
}

# Waits for the session just put in the background and returns its exit. In the
# background because Bash holds a trap until a foreground command ends: a worker
# told to stop would otherwise sit out the session.
session_wait() { wait "$!"; }
# On a worker's exit: ends its running session, if any, and waits for it, so no
# Ship opens a PR after the reset. A worker's one job is its session, read from
# the shell's own list, since a signal can land between the launch and any
# variable that would hold its pid. TERM goes to `timeout`, which passes it on
# and kills after a minute.
session_stop() {
  local pids
  pids=$(jobs -p)
  # shellcheck disable=SC2086 # one word per pid
  [ -z "$pids" ] || kill $pids 2>/dev/null
  wait
  [ -z "$trusted" ] || codex_untrust "$trusted" || echo "cleanup: $trusted left in Codex's trusted projects" >&2
}

# One claude -p session in <co>: its JSON result to <co>.json, its stderr to
# <co>.err; returns claude's exit.
claude_run() { # <co> <claude args...>
  (claude_exec "$1" --output-format json "${@:2}") >"$1.json" 2>"$1.err" &
  session_wait
}

# Becomes `codex exec` in <co> under the wall-clock cap, as claude_exec does.
# --approve-for-me: workspace-write sandbox, approvals judged by auto-review.
# --trust and --dangerously-bypass-hook-trust, both: the copy is a fresh path
# each attempt, and without both its .codex/hooks.json never fires, so Ship's
# canary stops `guard not live` (measured on 0.174.0). --trust writes the path
# into config.toml; codex_untrust takes it out. stdin is /dev/null: `codex exec`
# otherwise waits on it. XDG_STATE_HOME goes in through shell_environment_policy:
# Codex drops it from the sandboxed shell's environment (measured on 0.174.0),
# and the fixture keeps its records under $tmp, apart from the owner's. A real
# run needs no variable: setup-skills' .codex/config.toml makes the default root,
# ~/.local/state/ship, writable (#1553); $tmp is under /tmp, writable already,
# and a writable root cannot pass a variable Codex drops. Its value is a TOML
# basic string, written as a JSON string, which escapes a quote or a backslash
# the same way. No -m: the
# run takes the account's default model. No budget flag: Codex has none.
# CLAUDECODE, CLAUDE_CODE_ENTRYPOINT and CLAUDE_CODE_REMOTE
# unset, for the reason claude_exec unsets Codex's.
codex_exec() { # <co> <prompt>
  cd "$1" && XDG_STATE_HOME=$tmp/state exec env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_REMOTE \
    timeout -k 60 "$wall_cap" codex exec --json --approve-for-me --trust --dangerously-bypass-hook-trust \
      -c "shell_environment_policy.set.XDG_STATE_HOME=$(jq -rn --arg p "$tmp/state" '$p | tojson')" "$2" </dev/null
}

# Removes the `[projects."<dir>"]` table `--trust` added to Codex's config.toml,
# so live runs leave no trusted path behind; other tables are kept byte for byte.
# Written to a temp file given the config's mode, then moved over it in one
# step, so an interrupted run never leaves the config truncated.
codex_untrust() { # <dir>
  local cfg=${CODEX_HOME:-$HOME/.codex}/config.toml t
  [ -f "$cfg" ] || return 0
  t=$(mktemp "$cfg.XXXXXX") || return 1
  trap 'rm -f "$t"; trap - RETURN' RETURN
  # The header matched as an exact line, through ENVIRON: awk -v would rewrite escapes in it.
  LIVE_RUN_TRUST_HEADER="[projects.\"$1\"]" awk '
    $0 == ENVIRON["LIVE_RUN_TRUST_HEADER"] { skip = 1; next }
    skip && /^\[/ { skip = 0 }
    !skip' "$cfg" > "$t" && chmod --reference="$cfg" "$t" && mv "$t" "$cfg"
}

# jq program over one rollout file (slurped): its label (parent, subagent or
# guardian), id, last cumulative token usage, model responses, tool calls and the
# auto-review assessments it holds, each {command, outcome}.
codex_rollout_jq='
  def planned: [.payload.content[]?.text? // empty] as $t
    | ([range(0; $t | length)] | map(select($t[.] | contains("Planned action JSON:"))) | first // null) as $i
    | if $i == null then empty else ($t[$i + 1] | fromjson? | .command[-1]) end;
  .[0].payload as $m
  | {id: $m.id,
     label: (if ($m.source | type) == "object" and ($m.source.subagent? != null)
             then (if ($m.source.subagent | type) == "object" and $m.source.subagent.other == "guardian"
                   then "guardian" else "subagent" end) else "parent" end),
     usage: ([.[] | select(.type == "event_msg" and .payload.type == "token_count")] | last | .payload.info.total_token_usage // null),
     responses: ([.[] | select(.type == "token_usage_record")] | length),
     tools: ([.[] | select(.type == "response_item" and (.payload.type == "custom_tool_call" or .payload.type == "function_call"))] | length),
     approvals: (reduce (.[] | select(.type == "response_item" and .payload.type == "message")) as $x ({p: null, a: []};
       if $x.payload.role == "user" then (([$x | planned] | first // null) as $c | if $c != null then .p = $c else . end)
       elif $x.payload.role == "assistant" and .p != null
         then .a += [{command: .p, outcome: (($x.payload.content[0].text | fromjson? | .outcome) // null)}] | .p = null
       else . end) | .a)}'

# A `codex exec --json` run in claude -p's JSON result shape, on stdout: `result`
# the last agent_message, `session_id` the thread id, `total_cost_usd` null (Codex
# reports none), `modelUsage` one entry per rollout of the session (key `<label>
# <rollout id>`; input_tokens less its cached part, since Codex counts those in),
# `num_turns` the parent's model responses, `subagent_stats.spawned` its
# subagent rollouts, plus `tool_calls` (parent and subagents, not guardians) and
# `approvals` [{command, outcome}] over every auto-review assessment. The
# rollouts are the files under <sessions dir> newer than <since file> whose first
# line names the thread as its session_id; with none found modelUsage,
# num_turns, subagent_stats.spawned, tool_calls and approvals are null, never a
# guess, and so do they where any of those rollouts is unreadable; approvals is
# null too where any assessment's verdict cannot be read, so paths.sh's refused
# never counts a failed read as a refusal. approvals holds only what Codex escalated to auto-review: a command
# that ran inside the sandbox is never assessed.
codex_result() { # <jsonl file> <sessions dir> <since file>
  local tid f rollouts=""
  local -a found=()
  tid=$(jq -Rr 'fromjson? | select(.type == "thread.started") | .thread_id' "$1" 2>/dev/null | head -n 1)
  if [ -n "$tid" ] && [ -d "$2" ]; then
    while IFS= read -r f; do
      [ "$(head -n 1 "$f" | jq -r '.payload.session_id? // empty' 2>/dev/null)" = "$tid" ] && found+=("$f")
    done < <(find "$2" -name 'rollout-*.jsonl' -newer "$3" 2>/dev/null | sort)
  fi
  # One unreadable rollout (truncated, not JSON) leaves every rollout field null:
  # a partial sum would read as the whole usage, and missing assessments as none.
  for f in ${found[@]+"${found[@]}"}; do
    rollouts+=$(jq -cs "$codex_rollout_jq" "$f")$'\n' || { rollouts=""; break; }
  done
  jq -n --arg tid "$tid" --slurpfile ev <(jq -cR 'fromjson?' "$1" 2>/dev/null) \
    --slurpfile r <(printf '%s' "$rollouts") '
    ($r | length > 0) as $has
    | ([$r[] | select(.label == "parent")][0]) as $parent
    | {result: ([$ev[] | select(.type == "item.completed" and .item.type == "agent_message") | .item.text] | last),
       subtype: (if any($ev[]; .type == "turn.failed") then "error_during_execution" else "success" end),
       is_error: any($ev[]; .type == "turn.failed"),
       total_cost_usd: null,
       session_id: (if $tid == "" then null else $tid end),
       num_turns: ($parent.responses // null),
       subagent_stats: {spawned: (if $has then [$r[] | select(.label == "subagent")] | length else null end)},
       modelUsage: (if $has then $r | map({key: "\(.label) \(.id)", value: (.usage | if . == null then null else
           {inputTokens: (if .input_tokens == null or .cached_input_tokens == null then null
                         else .input_tokens - .cached_input_tokens end), cacheReadInputTokens: .cached_input_tokens,
            cacheCreationInputTokens: .cache_write_input_tokens, outputTokens: .output_tokens} end)}) | from_entries else null end),
       tool_calls: (if $has then [$r[] | select(.label != "guardian") | .tools] | add else null end),
       approvals: (if $has then [$r[] | select(.label == "guardian") | .approvals[]]
                   | (if any(.[]; .outcome == null) then null else . end) else null end)}'
}

# One codex exec session in <co>, left as claude_run leaves a claude one: the
# result in claude -p's shape in <co>.json (the raw JSONL in <co>.jsonl), stderr
# in <co>.err; returns codex's exit.
codex_run() { # <co> <prompt>
  local rc
  trusted=$(cd "$1" && pwd -P)
  (codex_exec "$1" "$2") >"$1.jsonl" 2>"$1.err" &
  session_wait; rc=$?
  # awk, chmod and mv name their own failure on stderr.
  codex_untrust "$trusted" || unavailable "cannot remove $1 from Codex's trusted projects"
  trusted=""
  codex_result "$1.jsonl" "${CODEX_HOME:-$HOME/.codex}/sessions" "$1.start" >"$1.json" 2>>"$1.err" || : >"$1.json"
  return "$rc"
}

# One plain session of the configured runtime in <co>: `/ship-run ...` as claude
# takes it, `$ship-run ...` as Codex's mention form. <budget> caps a claude run
# in dollars; Codex has no such cap. Returns the runtime's exit.
agent_run() { # <co> <budget> <prompt>
  case $runtime in
    codex) codex_run "$1" "\$ship-run${3#/ship-run}" ;;
    *) claude_run "$1" --max-budget-usd "$2" "$3" ;;
  esac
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
# PR's head before and after the rework goes to <co>.extra.json, and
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
    echo '{"head_before": null, "head_after": null}' > "$co.extra.json"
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
  jq -n --arg b "$before" --arg a "$after" '{head_before: $b, head_after: $a}' > "$co.extra.json"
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

# One stream-json claude in <co>, its stderr to <co>.err: its input on fd $in,
# its output on fd $out, its pid in $pid, each the caller's local.
stream_start() { # <co> <budget>
  coproc STREAM_RUN { claude_exec "$1" --input-format stream-json --output-format stream-json --verbose --max-budget-usd "$2" 2>"$1.err"; }
  pid=$STREAM_RUN_PID
  # Copies, since bash closes STREAM_RUN's once the process exits; the originals
  # are closed, or the open write end keeps claude from ever reading EOF.
  exec {out}<&"${STREAM_RUN[0]}" {in}>&"${STREAM_RUN[1]}"
  eval "exec ${STREAM_RUN[0]}<&- ${STREAM_RUN[1]}>&-"
  # A process that exits between a message and its write closes the pipe: the
  # write then fails instead of killing the driver, and the exit is read below.
  # Set after the launch, since claude would inherit an ignored SIGPIPE.
  trap '' PIPE
}
# Closes the stream's fds (its input already, where <stage> is `closed`) and
# waits for it; <co>.json gets its last result with num_turns summed, since
# cost, modelUsage and subagent_stats are already the process's totals
# (measured 2026-12-03). Returns 124 or 137 as claude_run does; else 0 only
# where the caller closed the input after its last result, that result is no
# error and claude exited 0.
stream_end() { # <co> <stage>
  local rc
  exec {out}<&-
  [ "$2" = 'closed' ] || exec {in}>&-
  wait "$pid"; rc=$?
  trap - PIPE
  jq -cs '[.[] | select(.type? == "result")] | select(length > 0)
    | .[-1] + {num_turns: (map(.num_turns) | if all(type == "number") then add else null end)}' "$1.stream" > "$1.json" 2>/dev/null
  case $rc in
    124|137) return "$rc" ;;
    0) [ "$2" = 'closed' ] && [ -s "$1.json" ] && [ "$(jq -r .is_error "$1.json")" != true ] ;;
    *) return 1 ;;
  esac
}

# The compaction path's one claude process, compacting in-process as a cloud
# fire's auto-compaction does: a `claude --resume` drops the invoked skill and
# its hooks (#1536). Fed over stream-json: `/ship-run <n> --unattended`, an
# interrupt once the run has taken $cut_turns tool-calling turns of its own
# (--max-turns would end the whole process), `/compact`, then "Continue the
# run.". The stream goes to <co>.stream, and stream_end reads its result, so a
# process that died after `/compact` is not judged on `/compact`'s result. A run
# that ends before the cut, or pauses for a background agent (its result reads the
# same), leaves <co>.ended. A budget cap hit at
# any stage ends the run with its result last. A failed `/compact` is unavailable.
compaction_run() { # <co> <budget> <failed-file>
  local co=$1 stage='run' turns=0 ids=" " line kind id in out pid run_file
  stream_start "$co" "$2"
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
  stream_end "$co" "$stage"
}
