# The `review` arm of `scorecard`, sourced by it: a week of rows against the targets,
# as `scorecard.sh --help` says. It reads the caller's $targets, $week, $now, $card and
# $dir, and exits.

# shellcheck disable=SC2154  # targets, week, now, card and dir come from scorecard.sh
[ -f "$targets" ] && jq -e 'type == "object" and all(.[]; type == "object" and (.max | type) == "number")' "$targets" >/dev/null 2>&1 \
  || sa_tooling "$targets: not a targets file, {<path>: {max: <number>}}"
# The Monday of the week `$now` falls in, less 7 days: the last full week.
[ -n "$week" ] || week=$(jq -rn --argjson n "$now" '($n - ($n | strftime("%u") | tonumber) * 86400 - 6 * 86400) | strftime("%Y-%m-%d")')
rows='[]'
[ -f "$card" ] && { rows=$(jq -sc . "$card" 2>/dev/null) || sa_tooling "$card: not JSON lines"; }
jq -c --arg w "$week" --slurpfile t "$targets" '
  def day($d): $d | strptime("%Y-%m-%d") | mktime;
  def at($p): getpath($p | split("."));
  . as $rows | (day($w)) as $from | ($from + 6 * 86400 | strftime("%Y-%m-%d")) as $to
  | ($from - 21 * 86400 | strftime("%Y-%m-%d")) as $four
  | (map(select(.day >= $w and .day <= $to)) | unique_by(.day)) as $days
  | ([range(7) | $from + . * 86400 | strftime("%Y-%m-%d")] - [$days[].day]) as $missing
  # A week with no row at all predates the scorecard: nothing to review.
  | if $missing != [] and $days != [] then error("week \($w): no row for \($missing | join(", ")); count it with row --day") else . end
  | {week: {from: $w, to: $to}, days: ($days | length),
     call_guard: {refused: ([$days[] | .call_guard.refused? // 0] | add // 0),
       merge_refused: ([$days[] | .call_guard.merge_refused? // 0] | add // 0)},
     ask_first: {untold: ([$days[] | .ask_first.untold? // 0] | add // 0)},
     denied: {calls: ([$days[] | .denied.calls? // 0] | add // 0)}, needs: (
      [[$days[] | .denied.calls? // 0] | add // 0 | select(. > 0)
        | "Context floor cut: \(.) calls named a denied tool, server or skill this week: fix the miss in a script or the fleet file."]
      + [$t[0] | to_entries[] | select(.value.slice == null) | .key as $k | .value.max as $max
        | [$days[] | at($k) | select(type == "number" and . > $max)] as $over
        | select($over | length > 0)
        | "Scorecard: \($k) missed its target of \($max) on \($over | length) of \($days | length) days (worst \($over | max))."]
      + [[$rows[] | .guards // {} | keys[]] | unique[] as $g
        | [$rows[] | select(.guards[$g] != null)] as $seen
        | [$seen[] | select(.day >= $four and .day <= $to)] as $in
        # Logged in each of the four weeks, and no block in them.
        | select(($seen | map(.day) | min) <= $four and all(range(4) as $k | ($from - (21 - 7 * $k) * 86400 | strftime("%Y-%m-%d")) as $a
                | ($from - (15 - 7 * $k) * 86400 | strftime("%Y-%m-%d")) as $b
                | any($in[]; .day >= $a and .day <= $b); .)
            and ([$in[] | .guards[$g].blocks] | add // 0) == 0)
        | "Scorecard: the \($g) guard blocked nothing for four weeks; delete it?"]
      + [$days[] | .ask_first.untold_calls[]? | "Scorecard: an ask-first \(.class) call at \(.at) had no ruling or cleared need before it: \(.call); read whether the owner told it."]
      + [$days[] | .questions.turns[]? | "Scorecard: the owner question at \(.at) (prompt \(.prompt_id)) held a changing call: \(.calls | map(.tool) | unique | join(", ")); read the turn and take its sender from t3_thread_read."])}' <<<"$rows" 2>"$dir/.scorecard-review.err" \
  || { e=$(sed -n 's/^jq: error ([^)]*): //p' "$dir/.scorecard-review.err" | head -n 1); rm -f "$dir/.scorecard-review.err"; sa_tooling "review failed: ${e:-jq error}"; }
rm -f "$dir/.scorecard-review.err"
exit 0
