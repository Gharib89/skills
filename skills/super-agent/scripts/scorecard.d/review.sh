# The `review` arm of `scorecard`, sourced by it: a week of rows against the targets,
# as `scorecard.sh --help` says, the week's quota balance from `quota.jsonl` beside the
# ledger and its Codex review numbers from `review-checks.jsonl` there too
# (scorecard/README.md defines them). It reads the caller's
# $targets, $week, $now, $card, $dir and $doc, and exits.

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
# review-checks.jsonl, one `review-check` decision per line, read the same way.
creads=null
[ ! -f "$dir/review-checks.jsonl" ] || creads=$(jq -sc . "$dir/review-checks.jsonl" 2>/dev/null) || sa_tooling "$dir/review-checks.jsonl: not JSON lines"
jq -c --arg w "$week" --slurpfile t "$targets" --argjson q "$qreads" --argjson c "$creads" --argjson lim "$(jq -c '.review_limits // []' <<<"$doc")" "$sa_quota_jq"'
  def day($d): $d | strptime("%Y-%m-%d") | mktime;
  def at($p): getpath($p | split("."));
  # The instance'"'"'s weekly bucket: `week` (a Claude or Codex account'"'"'s all-models cap), else the
  # weekly bucket with the most left, since any bucket with room can still take a job.
  def weekly: [.buckets[] | select(.window == "weekly")] | if length == 0 then null
    else (map(select(.id == "week")) | first) // max_by(.remaining) end;
  def five_hour: [.buckets[] | select(.window == "5h")] | if length == 0 then null else min_by(.remaining) end;
  # What each instance read in the week: {id, driver, rem, rs, hit} per available instance of a driver
  # `quota` reads that has a weekly bucket; `hit` is that instance under a quota floor in that read
  # (its weekly remaining under the reserve, or its 5h bucket under its floor, on any driver, each as
  # `inst_floors` reads it for that instance).
  def samples($reads; $from; $end):
    ($reads | map(select((.read_at | fromdate) as $t | $t >= $from and $t < $end)) | sort_by(.read_at))[]
    | (.floors // {}) as $f | (.providers // {} | to_entries[])
    | select(.value.status == "available" and (.value.driver | quota_read))
    | (.value | weekly) as $b | select($b != null) | (.value | inst_floors($f)) as $fl
    | {id: .key, driver: .value.driver, rem: $b.remaining, rs: $b.resets_at,
       hit: ($b.remaining < $fl.weekly_reserve
         or ((.value | five_hour) as $h | $h != null and $h.remaining < $fl.five_hour))};
  # The weekly windows that ended in the week, {id, driver, rem}: a window ends at an instance'"'"'s last
  # read before a read with another weekly reset, or at its last read when that reset falls inside the week.
  def ended($s; $from; $end):
    [$s | map(select(.rs != null)) | group_by(.id)[] | . as $r | range(0; length) as $i | $r[$i]
      | select(if $i + 1 < ($r | length) then $r[$i + 1].rs != .rs else .rs >= $from and .rs < $end end)
      | {id, driver, rem}];
  # The first pair of instances in the week where one hit its quota floor and another ended a
  # weekly window with over 30% left.
  def imbalance($reads; $from; $end):
    [samples($reads; $from; $end)] as $s
    | ($s | map(select(.hit) | .id) | unique) as $hit
    | [ended($s; $from; $end)[] | select(.rem > 0.3) | {id, rem}] as $spare
    | [$hit[] as $a | $spare[] | select(.id != $a) | {hit: $a, spare: .id, remaining: .rem}] | first;
  # Each codex window that ended in the week, the weekly quota it left unused in points.
  def weekly_unused($reads; $from; $end):
    [ended([samples($reads; $from; $end)]; $from; $end)[] | select(.driver == "codex") | {instance: .id, unused: (.rem * 100 | round)}];
  # The share of the week'"'"'s distinct PRs (repo#pr, the last decision on one counting) the check let
  # through to a request, by size; null for a size with no PR.
  def read_share($c; $from; $end):
    ([$c[] | select(.size != null and .verdict != "unchecked" and ((.at | fromdate) as $t | $t >= $from and $t < $end))]
      | sort_by(.at) | group_by("\(.repo)#\(.pr)") | map(last)) as $d
    | def share($z): [$d[] | select(.size == $z)] as $x
        | if ($x | length) == 0 then null else (([$x[] | select(.verdict == "request")] | length) / ($x | length) * 1000 | round) / 1000 end;
      {large: share("large"), small: share("small")};
  # The week'"'"'s codex usage-limit notices (the ledger'"'"'s open `review_limits` rows, so a notice already
  # cleared is not seen) that came after a request the check let through in that repo.
  def refused_after_pass($c; $lim; $from; $end):
    [$lim[] | select(.reviewer == "codex" and ((.since | fromdate) as $t | $t >= $from and $t < $end))
      | . as $l | select(any($c[]; (.repo // "" | ascii_downcase) == ($l.repo | ascii_downcase) and .verdict == "request" and (.at | fromdate) <= ($l.since | fromdate)))
      | .repo];
  . as $rows | (day($w)) as $from | ($from + 6 * 86400 | strftime("%Y-%m-%d")) as $to
  | (if $q == null then null else imbalance($q; $from; $from + 7 * 86400) end) as $pair
  | (if $q == null then null else weekly_unused($q; $from; $from + 7 * 86400) end) as $wu
  | (if $c == null then null else refused_after_pass($c; $lim; $from; $from + 7 * 86400) end) as $ref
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
     quota: {imbalanced: (if $q == null then null elif $pair == null then 0 else 1 end)},
     codex_reviews: {read_share: (if $c == null then null else read_share($c; $from; $from + 7 * 86400) end),
       weekly_unused: $wu, refused_after_pass: (if $ref == null then null else $ref | length end)}, needs: (
      [[$days[] | .denied.calls? // 0] | add // 0 | select(. > 0)
        | "Context floor cut: \(.) calls named a denied tool, server or skill this week: fix the miss in a script or the fleet file."]
      + [$t[0] | to_entries[] | select(.value.slice == null) | .key as $k | .value.max as $max
        | [$days[] | at($k) | select(type == "number" and . > $max)] as $over
        | select($over | length > 0)
        | "Scorecard: \($k) missed its target of \($max) on \($over | length) of \($days | length) days (worst \($over | max))."]
      + [$t[0]["quota.imbalanced"] // empty | select(.slice == null and $pair != null and 1 > .max)
        | "Scorecard: quota.imbalanced missed its target of \(.max): \($pair.hit) hit its quota floor while \($pair.spare) ended a weekly window with \($pair.remaining * 100 | round)% left; read whether routing should have spent \($pair.spare) first."]
      + [$t[0]["codex_reviews.weekly_unused"] // empty | select(.slice == null) | .max as $max
        | ($wu // []) | map(select(.unused > $max)) | max_by(.unused) // empty
        | "Scorecard: codex_reviews.weekly_unused missed its target of \($max): \(.instance) ended a weekly window with \(.unused)% unused; read whether the quota check skipped reviews it should have requested."]
      + [$t[0]["codex_reviews.refused_after_pass"] // empty | select(.slice == null and $ref != null and ($ref | length) > .max) | .max as $max
        | "Scorecard: codex_reviews.refused_after_pass missed its target of \($max): \($ref | length) Codex usage-limit \(if ($ref | length) == 1 then "notice followed" else "notices followed" end) a request the check passed (\($ref | unique | join(", "))); read whether the check'"'"'s floors or its reading are wrong."]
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
