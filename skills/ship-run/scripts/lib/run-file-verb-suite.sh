#!/usr/bin/env bash
# Run-file mechanic: the suite verb. Sourced by ../run-file.sh, never run.
# shellcheck disable=SC2154,SC2034 # shares the globals of run-file.sh (file, head, verb, usage)
#
#   run-file suite <name> <where> -- <command>...
#
# An audit's local suite (the full rung, an e2e leg CI skips), told flaky from
# broken (#1601). <command> runs as `probe` runs it, and once more when it
# fails, the failed run being the warm-up (a cold bundle, a server). It appends
# one line under `## Verification`: `Suite: <name>: pass at <sha>`, `flaky at
# <sha>: exit <n> then 0: <first run's last line>` or `break at <sha>: exit <n>
# then <m>: <re-run's last line>`, <sha> the HEAD it ran on. `gate clean` holds
# on a name whose last line is a break or is not stamped at the head, since no
# merge carries a suite's pass: an audit re-runs it after any base move.
#
# stdout: {run_file, name, result, exits[], head, last}; result pass, flaky or
#   break, exits each run's status, last the quoted run's last line
# exit: 0 pass or flaky · 1 break · 2 malformed invocation (a name holding ': '
#   or opening on `-`, no command), writing nothing
name=${1:-}
case $name in '' | -*) ship_tooling "$usage" ;; esac
case $name in *": "* | *$'\n'*) ship_tooling "a suite's name ends at its line's first ': ', so it cannot hold ': ' or a newline" ;; esac
shift
where=()
while [ $# -gt 0 ] && [ "$1" != -- ]; do where+=("$1"); shift; done
[ "${1:-}" = -- ] && [ $# -ge 2 ] || ship_tooling "$usage"
shift
[ -n "$1" ] || ship_tooling "suite needs a command: its first word is empty"
parse_file ${where[@]+"${where[@]}"}
no_extra
top=$(git rev-parse --show-toplevel 2>/dev/null) || ship_tooling "suite runs its command at the checkout top: not inside a git checkout"
head=$(git -C "$top" rev-parse HEAD 2>/dev/null) || ship_tooling "suite records the head it ran on: $top has no commit"
exits=() lasts=()
while [ "${#exits[@]}" -lt 2 ]; do
  output=$(cd "$top" && "$@" </dev/null 2>&1)
  exits+=($?)
  # The last nonblank line, trimmed, as `probe` records it.
  l=$(printf '%s\n' "$output" | awk '{ sub(/\r$/, "") } NF { l = $0 } END { sub(/^[ \t]+/, "", l); sub(/[ \t]+$/, "", l); print l }')
  lasts+=("${l:-(no output)}")
  [ "${exits[-1]}" -ne 0 ] || break
done
# A flaky line quotes the failed run, a break line the re-run.
case ${#exits[@]}:${exits[-1]} in
  1:0) result=pass last=${lasts[0]} line="Suite: $name: pass at $head" ;;
  2:0) result=flaky last=${lasts[0]} line="Suite: $name: flaky at $head: exit ${exits[0]} then 0: ${lasts[0]}" ;;
  *) result=break last=${lasts[1]} line="Suite: $name: break at $head: exit ${exits[0]} then ${exits[1]}: ${lasts[1]}" ;;
esac
append_to_section "## Verification" "$line"
jq -cn --arg f "$file" --arg n "$name" --arg r "$result" --arg x "${exits[*]}" --arg h "$head" --arg l "$last" \
  '{run_file: $f, name: $n, result: $r, exits: ($x | split(" ") | map(tonumber)), head: $h, last: $l}'
[ "$result" != break ]
