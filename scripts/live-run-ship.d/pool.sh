#!/usr/bin/env bash
# live-run-ship: the pool that runs attempts side by side. Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2034,SC2154 # variables the sourcing script sets and reads
#
# Each attempt is one worker, a background subshell with a folder of its own,
# $tmp/<path>-<attempt>, as its tmp: `out` its stdout, `runs` its record, `rc`
# its exit, written last, once its cleanup is done. Every global the attempt
# sets (issue, mark, run_heads, run_key, seed_sha) is that subshell's copy, and
# its EXIT trap resets what it left on the fixture. The parent alone holds the
# lock and starts retries, so every live attempt starts with a refresh.

# <path>: a mechanic-level path, which touches nothing on the fixture.
is_mechanic() { case $1 in head-moved|reviewer-outage|skipped-self-review) ;; *) return 1 ;; esac; }

worker_exit() { # <exit>
  trap '' TERM # a second one would cut the cleanup
  # A stop inside a stream's `IFS= read` gets here with that empty IFS, under
  # which reset_host cannot split a PR's number from its head.
  IFS=$' \t\n'
  session_stop
  reset_host
  # The attempt clears its issue after its own reset, so a main that reset could
  # not put back is tried once more here.
  reset_main
  echo "$1" > "$tmp/rc"
}
worker() { # <path> <attempt>
  trap 'worker_exit "$?"' EXIT
  trap 'exit 2' TERM
  tmp=$tmp/$1-$2
  if is_mechanic "$1"; then stub_attempt "$1" "$2"; else attempt "$1" "$2"; fi
}

launch() { # <path> <attempt>
  mkdir "$tmp/$1-$2" || unavailable "cannot make a folder for $1"
  is_mechanic "$1" || lock_refresh
  (worker "$1" "$2") > "$tmp/$1-$2/out" &
  workers[$1 $2]=$!
}

# Runs each path, at most <cap> attempts at once, a path's failed first attempt
# retried ahead of the paths still queued. An attempt that ends `unavailable`
# ends the driver with that line; the EXIT trap stops the others.
run_pool() { # <cap> <path>...
  local cap=$1 queue=() key dir rc landed
  shift
  for key; do queue+=("$key 1"); done
  while [ $(( ${#queue[@]} + ${#workers[@]} )) -gt 0 ]; do
    while [ "${#queue[@]}" -gt 0 ] && [ "${#workers[@]}" -lt "$cap" ]; do
      launch "${queue[0]% *}" "${queue[0]#* }"
      queue=("${queue[@]:1}")
    done
    landed=false
    for key in "${!workers[@]}"; do
      dir=$tmp/${key/ /-}
      # No rc and no process: killed past its trap.
      [ -s "$dir/rc" ] || ! kill -0 "${workers[$key]}" 2>/dev/null || continue
      landed=true
      unset "workers[$key]"
      rc=$(cat "$dir/rc" 2>/dev/null) || rc=none
      if [ -s "$dir/runs" ] && [ "$rc" = 0 ]; then
        :
      elif [ -s "$dir/runs" ] && [ "$rc" = 1 ]; then
        [ "${key#* }" = 2 ] || queue=("${key% *} 2" "${queue[@]}")
      elif [ -s "$dir/out" ]; then
        cat "$dir/out"; exit 2
      else
        # Killed past its trap, its session may still be running: the lock is left
        # to expire, which outlasts any session, and the next driver sweeps.
        lock_sha=""
        echo "live-run: the fixture lock is left to expire; the ${key% *} attempt reset nothing" >&2
        unavailable "the ${key% *} attempt ended with no result (exit $rc)"
      fi
    done
    [ "$landed" = true ] || wait -n
  done
}

# On the driver's exit: ends every running worker and waits until each has reset
# its own issue, PRs and branches. The shell's own job list, not `workers`: a
# signal can land between a launch and its entry there.
stop_workers() {
  local pids
  pids=$(jobs -p)
  # shellcheck disable=SC2086 # one word per pid
  [ -z "$pids" ] || kill $pids 2>/dev/null
  wait
}
