# The `review` arm of `scorecard`, sourced by it: the rows of a week, or of a window of work days, against the targets,
# as `scorecard.sh --help` says, the week's quota balance from `quota.jsonl` beside the
# ledger and its Codex review numbers from `review-checks.jsonl` there too
# and the host's merged PRs for the landed share (scorecard/README.md defines them). It reads the caller's
# $targets, $week, $from, $work_days, $fleet, $now, $card, $dir, $doc and $ledger, and exits.

# shellcheck disable=SC2154  # targets, week, from, work_days, fleet, now, card, dir, doc and ledger come from scorecard.sh
[ -f "$targets" ] && jq -e 'type == "object" and all(.[]; type == "object" and (.max | type) == "number")' "$targets" >/dev/null 2>&1 \
  || sa_tooling "$targets: not a targets file, {<path>: {max: <number>}}"
# The Monday of the week `$now` falls in, less 7 days: the last full week.
# The days read: the seven of a week, where a week with no row at all is no review yet,
# or the first $work_days days from $from whose weekday is in the fleet's work week.
if [ -n "$from" ]; then
  ww=$(sa_work_week "$fleet") || { printf '%s\n' "$ww"; exit 2; }
  win=$(jq -cn --arg f "$from" --argjson n "$work_days" --argjson ww "$ww" '($f | strptime("%Y-%m-%d") | mktime) as $s
    | [limit($n; range(0; 7 * $n) | $s + . * 86400 | select(strftime("%w") | tonumber | IN($ww[])) | strftime("%Y-%m-%d"))]')
  label="work days from $from" strict=true
else
  [ -n "$week" ] || week=$(jq -rn --argjson n "$now" '($n - ($n | strftime("%u") | tonumber) * 86400 - 6 * 86400) | strftime("%Y-%m-%d")')
  win=$(jq -cn --arg w "$week" '($w | strptime("%Y-%m-%d") | mktime) as $s | [range(7) | $s + . * 86400 | strftime("%Y-%m-%d")]')
  label="week $week" strict=false
fi
rows='[]'
[ -f "$card" ] && { rows=$(jq -sc . "$card" 2>/dev/null) || sa_tooling "$card: not JSON lines"; }
# quota.jsonl, one read per line: absent is null (no history yet), malformed is refused by name.
qreads=null
[ ! -f "$dir/quota.jsonl" ] || qreads=$(jq -sc . "$dir/quota.jsonl" 2>/dev/null) || sa_tooling "$dir/quota.jsonl: not JSON lines"
# review-checks.jsonl, one `review-check` decision per line, read the same way.
creads=null
[ ! -f "$dir/review-checks.jsonl" ] || creads=$(jq -sc . "$dir/review-checks.jsonl" 2>/dev/null) || sa_tooling "$dir/review-checks.jsonl: not JSON lines"
# The window's merged PRs, for `codex_reviews.landed`: {key, at, size, landed} per PR, from one
# GraphQL search per repo the review's sources name (scorecard/README.md lists them). The search
# reads whole dates, so it runs a day wider each side and the review keeps the PRs merged in the
# window. A PR's first 100 reviews and comments are read: one in the window with more and no round
# among them is no answer, and so is a search matching more PRs than it returns (GitHub's search
# stops at 1,000 results). No repo named, or any repo the host does not answer for, leaves it null,
# so a failed read never reads as 0; a failed read names its repo and reason on stderr.
afile=$ledger.archive.jsonl; [ -f "$afile" ] || afile=/dev/null
repos=$(jq -r --argjson win "$win" --argjson c "$creads" --slurpfile a "$afile" "$sa_jq_norm"'
  [((.entries // {})[] | .repo), ($a[] | select((.updated_at // "" | tostring)[:10] >= $win[0]) | .repo),
   (($c // [])[] | select((.at // "" | tostring)[:10] | IN($win[])) | .repo)] | map(strings | norm_repo) | unique[]' <<<"$doc" 2>/dev/null) \
  || sa_tooling "$afile: not JSON lines"
merged=null
if [ -n "$repos" ]; then
  span=$(jq -rn --argjson win "$win" 'def d($s; $k): $s | strptime("%Y-%m-%d") | mktime + $k * 86400 | strftime("%Y-%m-%d");
    "\(d($win[0]; -1))..\(d($win[-1]; 1))"')
  query='query($q: String!, $endCursor: String) { search(query: $q, type: ISSUE, first: 50, after: $endCursor) {
    issueCount pageInfo { hasNextPage endCursor } nodes { ... on PullRequest { number mergedAt additions deletions
    repository { nameWithOwner } reviews(first: 100) { totalCount nodes { author { login } } }
    comments(first: 100) { totalCount nodes { author { login } body } } } } } }'
  merged='[]' rerr=$(mktemp)
  trap 'rm -f "$rerr"' EXIT
  while IFS= read -r repo; do
    prs=$(gh api graphql --paginate -f q="repo:$repo is:pr is:merged merged:$span" -f query="$query" 2>"$rerr" \
      | jq -sce --argjson win "$win" "$sa_jq_norm$sa_jq_codex"'(codex_login | norm) as $cx
        | if length > 0 and all(.[]; (.data.search.nodes | type) == "array" and (.data.search.issueCount | type) == "number")
          then . else error("no search answer") end
        | (map(.data.search.issueCount) | max) as $count
        | [.[].data.search.nodes[] | select(.number != null)
          | {key: "\(.repository.nameWithOwner | norm_repo)#\(.number)", at: .mergedAt, size: (.additions + .deletions | diff_size),
             landed: (any(.reviews.nodes[]; (.author.login // "" | norm) == $cx)
               or any(.comments.nodes[]; (.author.login // "" | norm) == $cx and is_clean)),
             more: (.reviews.totalCount > (.reviews.nodes | length) or .comments.totalCount > (.comments.nodes | length))}
          | if .more and (.landed | not) and (.at[:10] | IN($win[])) then error("more than 100 reviews or comments") else del(.more) end]
        | if $count > (unique_by(.key) | length) then error("search capped at 1000 results") else . end' 2>>"$rerr") \
      || { printf 'landed: %s: %s\n' "$repo" "$(sed -n '/./{s/^jq: error (at [^)]*): //;p;q;}' "$rerr" | cut -c1-200)" >&2; merged=null; break; }
    merged=$(jq -c --argjson r "$prs" '. + $r' <<<"$merged")
  done <<<"$repos"
fi
jq -c --argjson win "$win" --arg label "$label" --argjson strict "$strict" --slurpfile t "$targets" --argjson q "$qreads" --argjson c "$creads" --argjson m "$merged" --argjson lim "$(jq -c '.review_limits // []' <<<"$doc")" "$sa_jq_norm$sa_quota_jq"'
  def day($d): $d | strptime("%Y-%m-%d") | mktime;
  def at($p): getpath($p | split("."));
  # A time in one of the window'"'"'s days: a work-day window skips the days between its work days.
  def inwin($t): $t | strftime("%Y-%m-%d") | IN($win[]);
  # What each instance read in the week: {id, driver, rem, rs, hit} per available instance of a driver
  # `quota` reads that has a weekly bucket; `hit` is that instance under a quota floor in that read,
  # as `limit_state` judges it (the read'"'"'s own time is the clock for the last-hour reserve).
  def samples($reads):
    ($reads | map(select(inwin(.read_at | fromdate))) | sort_by(.read_at))[]
    | (.read_at | fromdate) as $at | (.floors // {}) as $f | (.providers // {} | to_entries[])
    | select(.value.status == "available" and (.value.driver | quota_read))
    | (.value | limit_state($f; $at)) as $s | select($s.weekly != null)
    | {id: .key, driver: .value.driver, rem: $s.weekly.remaining, rs: $s.weekly.resets_at, hit: ($s.hit != null)};
  # The weekly windows that ended in the week, {id, driver, rem}: a window ends at an instance'"'"'s last
  # read before a read with another weekly reset, or at its last read when that reset falls inside the week.
  def ended($s):
    [$s | map(select(.rs != null)) | group_by(.id)[] | . as $r | range(0; length) as $i | $r[$i]
      | select(if $i + 1 < ($r | length) then $r[$i + 1].rs != .rs else inwin(.rs) end)
      | {id, driver, rem}];
  # The first pair of instances in the week where one hit its quota floor and another ended a
  # weekly window with over 30% left.
  def imbalance($reads):
    [samples($reads)] as $s
    | ($s | map(select(.hit) | .id) | unique) as $hit
    | [ended($s)[] | select(.rem > 0.3) | {id, rem}] as $spare
    | [$hit[] as $a | $spare[] | select(.id != $a) | {hit: $a, spare: .id, remaining: .rem}] | first;
  # Each codex window that ended in the week, the weekly quota it left unused in points.
  def weekly_unused($reads):
    [ended([samples($reads)])[] | select(.driver == "codex") | {instance: .id, unused: (.rem * 100 | round)}];
  # {large, small}: the share (3 places) of the PRs $p of each size for which f holds; null for a size with none.
  def shares($p; f):
    def share($z): [$p[] | select(.size == $z)] as $x
      | if ($x | length) == 0 then null else (([$x[] | select(f)] | length) / ($x | length) * 1000 | round) / 1000 end;
    {large: share("large"), small: share("small")};
  # The share of the week'"'"'s distinct PRs (repo#pr, the last decision on one counting) the check let
  # through to a request, by size; null for a size with no PR.
  def read_share($c):
    ([$c[] | select(.size != null and .verdict != "unchecked" and inwin(.at | fromdate))]
      | sort_by(.at) | group_by("\(.repo // "" | norm_repo)#\(.pr)") | map(last)) as $d
    | shares($d; .verdict == "request");
  # The share of the window'"'"'s merged PRs (repo#pr) Codex landed a round on, by size; null for a
  # size with no PR.
  def landed($m): shares([$m[] | select(inwin(.at | fromdate))] | unique_by(.key); .landed);
  # The week'"'"'s codex usage-limit notices (the ledger'"'"'s open `review_limits` rows, so a notice already
  # cleared is not seen) that came after a request the check let through in that repo in the same
  # week: an older week'"'"'s request says nothing about this notice.
  def refused_after_pass($c; $lim):
    [$lim[] | select(.reviewer == "codex" and inwin(.since | fromdate))
      | . as $l | select(any($c[]; (.repo // "" | norm_repo) == ($l.repo | norm_repo) and .verdict == "request"
          and inwin(.at | fromdate) and (.at | fromdate) <= ($l.since | fromdate)))
      | .repo];
  . as $rows | $win[0] as $w | $win[-1] as $to | day($w) as $from
  | (if $q == null then null else imbalance($q) end) as $pair
  | (if $q == null then null else weekly_unused($q) end) as $wu
  | (if $c == null then null else refused_after_pass($c; $lim) end) as $ref
  | ($from - 21 * 86400 | strftime("%Y-%m-%d")) as $four
  | (map(select(.day | IN($win[]))) | unique_by(.day)) as $days
  | ($win - [$days[].day]) as $missing
  # A week with no row at all predates the scorecard: nothing to review.
  | if $missing != [] and ($strict or $days != []) then error("\($label): no row for \($missing | join(", ")); count it with row --day") else . end
  | {week: {from: $w, to: $to}, days: ($days | length),
     call_guard: {refused: ([$days[] | .call_guard.refused? // 0] | add // 0),
       merge_refused: ([$days[] | .call_guard.merge_refused? // 0] | add // 0)},
     ask_first: {untold: ([$days[] | .ask_first.untold? // 0] | add // 0)},
     denied: {calls: ([$days[] | .denied.calls? // 0] | add // 0)},
     quota: {imbalanced: (if $q == null then null elif $pair == null then 0 else 1 end)},
     codex_reviews: {read_share: (if $c == null then null else read_share($c) end),
       landed: (if $m == null then null else landed($m) end),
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
