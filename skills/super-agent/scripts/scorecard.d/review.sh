# The `review` arm of `scorecard`, sourced by it: a week of rows against the targets,
# as `scorecard.sh --help` says, and the week's quota balance from `quota.jsonl`
# beside the ledger (scorecard/README.md defines both). It reads the caller's
# $targets, $week, $now, $card and $dir, and exits.

# shellcheck disable=SC2154  # targets, week, now, card and dir come from scorecard.sh
[ -f "$targets" ] && jq -e 'type == "object" and all(.[]; type == "object" and (.max | type) == "number")' "$targets" >/dev/null 2>&1 \
  || sa_tooling "$targets: not a targets file, {<path>: {max: <number>}}"
# The Monday of the week `$now` falls in, less 7 days: the last full week.
[ -n "$week" ] || week=$(jq -rn --argjson n "$now" '($n - ($n | strftime("%u") | tonumber) * 86400 - 6 * 86400) | strftime("%Y-%m-%d")')
rows='[]'
[ -f "$card" ] && { rows=$(jq -sc . "$card" 2>/dev/null) || sa_tooling "$card: not JSON lines"; }
# quota.jsonl, one read per line: absent is null (no history yet), malformed is refused by name.
qreads=null
[ ! -f "$dir/quota.jsonl" ] || qreads=$(jq -sc . "$dir/quota.jsonl" 2>/dev/null) || sa_tooling "$dir/quota.jsonl: not JSON lines"
jq -c --arg w "$week" --slurpfile t "$targets" --argjson q "$qreads" "$sa_quota_jq"'
  def day($d): $d | strptime("%Y-%m-%d") | mktime;
  def at($p): getpath($p | split("."));
  # The instance'"'"'s weekly bucket: `week` (a Claude or Codex account'"'"'s all-models cap), else the
  # weekly bucket with the most left, since any bucket with room can still take a job.
  def weekly: [.buckets[] | select(.window == "weekly")] | if length == 0 then null
    else (map(select(.id == "week")) | first) // max_by(.remaining) end;
  def five_hour: [.buckets[] | select(.window == "5h")] | if length == 0 then null else min_by(.remaining) end;
  # The first pair of instances in the week where one hit its quota floor (its weekly
  # remaining under the reserve, or its 5h bucket under its floor, on any driver, each as
  # `inst_floors` reads it for that instance) and another ended a
  # weekly window with over 30% left: a window ends at an instance'"'"'s last read before a read
  # with another weekly reset, or at its last read when that reset falls inside the week.
  def imbalance($reads; $from; $end):
    ($reads | map(select((.read_at | fromdate) as $t | $t >= $from and $t < $end)) | sort_by(.read_at)) as $in
    | [$in[] | .read_at as $at | (.floors // {}) as $f | (.providers // {} | to_entries[])
        | select(.value.status == "available" and (.value.driver | quota_read))
        | (.value | weekly) as $b | select($b != null) | (.value | inst_floors($f)) as $fl
        | {id: .key, rem: $b.remaining, rs: $b.resets_at,
           hit: ($b.remaining < $fl.weekly_reserve
             or ((.value | five_hour) as $h | $h != null and $h.remaining < $fl.five_hour))}] as $s
    | ($s | map(select(.hit) | .id) | unique) as $hit
    | [$s | map(select(.rs != null)) | group_by(.id)[] | . as $r | range(0; length) as $i | $r[$i]
        | select(if $i + 1 < ($r | length) then $r[$i + 1].rs != .rs else .rs >= $from and .rs < $end end)
        | select(.rem > 0.3) | {id, rem}] as $spare
    | [$hit[] as $a | $spare[] | select(.id != $a) | {hit: $a, spare: .id, remaining: .rem}] | first;
  . as $rows | (day($w)) as $from | ($from + 6 * 86400 | strftime("%Y-%m-%d")) as $to
  | (if $q == null then null else imbalance($q; $from; $from + 7 * 86400) end) as $pair
  | ($from - 21 * 86400 | strftime("%Y-%m-%d")) as $four
  | (map(select(.day >= $w and .day <= $to)) | unique_by(.day)) as $days
  | ([range(7) | $from + . * 86400 | strftime("%Y-%m-%d")] - [$days[].day]) as $missing
  # A week with no row at all predates the scorecard: nothing to review.
  | if $missing != [] and $days != [] then error("week \($w): no row for \($missing | join(", ")); count it with row --day") else . end
  | {week: {from: $w, to: $to}, days: ($days | length),
     call_guard: {refused: ([$days[] | .call_guard.refused? // 0] | add // 0),
       merge_refused: ([$days[] | .call_guard.merge_refused? // 0] | add // 0)},
     ask_first: {untold: ([$days[] | .ask_first.untold? // 0] | add // 0)},
     denied: {calls: ([$days[] | .denied.calls? // 0] | add // 0)},
     quota: {imbalanced: (if $q == null then null elif $pair == null then 0 else 1 end)}, needs: (
      [[$days[] | .denied.calls? // 0] | add // 0 | select(. > 0)
        | "Context floor cut: \(.) calls named a denied tool, server or skill this week: fix the miss in a script or the fleet file."]
      + [$t[0] | to_entries[] | select(.value.slice == null) | .key as $k | .value.max as $max
        | [$days[] | at($k) | select(type == "number" and . > $max)] as $over
        | select($over | length > 0)
        | "Scorecard: \($k) missed its target of \($max) on \($over | length) of \($days | length) days (worst \($over | max))."]
      + [$t[0]["quota.imbalanced"] // empty | select(.slice == null and $pair != null and 1 > .max)
        | "Scorecard: quota.imbalanced missed its target of \(.max): \($pair.hit) hit its quota floor while \($pair.spare) ended a weekly window with \($pair.remaining * 100 | round)% left; read whether routing should have spent \($pair.spare) first."]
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
