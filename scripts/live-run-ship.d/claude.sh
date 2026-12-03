#!/usr/bin/env bash
# live-run-ship: the claude sessions a live path runs. Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2154 # variables the sourcing script sets and reads
# The run's Run file, under the XDG_STATE_HOME the driver points into $tmp; nothing where none was written.
run_file_of() { find "$tmp/state" -path "*/ship-$issue/run.md" 2>/dev/null | head -n 1; }
# A claude JSON result's subtype, nothing where it has none or is not JSON.
subtype_of() { jq -r '.subtype? // empty' "$1" 2>/dev/null; }

# One claude -p session in the fixture copy <co>, under the wall-clock cap: its
# JSON result to <co>.json, its stderr to <co>.err; returns claude's exit.
# -k: a claude that outlives SIGTERM by a minute is killed, and timeout then
# exits 137 instead of 124; a 137 before the cap is claude killed by another hand.
claude_run() { # <co> <claude args...>
  local co=$1; shift
  (cd "$co" && XDG_STATE_HOME=$tmp/state timeout -k 60 "$wall_cap" claude -p --model sonnet --permission-mode auto \
    --output-format json "$@") >"$co.json" 2>"$co.err"
}

# The compaction path's second and third sessions, after a cut that exited at
# the turn cap: `/compact`, then the resume. <co>.json ends as the resume's
# result with cost, turns, subagents and per-model usage summed over all three.
# Returns the resume's exit; a failed `/compact` is unavailable.
compact_and_resume() { # <co> <budget> <failed-file>
  local sid run_file
  run_file=$(run_file_of)
  # A cut before the Run file, or after phase 9 opened (its start time stamped), compacts nothing mid-run.
  if [ -z "$run_file" ] || grep -qE '^- \[[ x]\] 9 · .*\([0-9]{2}:[0-9]{2}→' "$run_file"; then
    echo "cut: turn $cut_turns landed outside phases 0 to 8" >> "$3"
  fi
  sid=$(jq -r '.session_id // empty' "$1.json") && [ -n "$sid" ] || unavailable "the cut session has no session_id"
  mv "$1.json" "$1.cut.json"
  claude_run "$1" --resume "$sid" /compact || { tail -n 40 "$1.err" >&2; unavailable "claude /compact failed"; }
  mv "$1.json" "$1.compact.json"
  claude_run "$1" --resume "$sid" --max-budget-usd "$2" "Continue the run."
  local rc=$?
  # Summed only where every session reports the field; each model's usage is
  # kept under its session's index, so the record's per-model sum covers all.
  jq -s 'def tot(f): if all(.[]; f | type == "number") then map(f) | add else null end;
    .[-1] + {session_id: .[0].session_id, total_cost_usd: tot(.total_cost_usd), num_turns: tot(.num_turns),
      subagent_stats: {spawned: tot(.subagent_stats.spawned)},
      modelUsage: (if all(.[]; .modelUsage | type == "object")
        then [to_entries[] | .key as $i | .value.modelUsage | to_entries[] | {key: "\($i):\(.key)", value}] | from_entries
        else null end)}' "$1.cut.json" "$1.compact.json" "$1.json" > "$1.all.json" 2>/dev/null \
    || { head -c 2000 "$1.json" >&2; unavailable "cannot sum the compaction sessions' usage"; }
  mv "$1.all.json" "$1.json"
  return "$rc"
}
