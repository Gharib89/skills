# The need threads in a day's row, sourced by `scorecard row` (scorecard/README.md defines the
# number): `needs.away`, the blocking needs raised while away (the `needs-alerts.jsonl` lines
# `status` marks `away`), those that reached the phone as a need thread that asked the owner
# (an `asked` line of `need-threads.jsonl` after that alert and before the next one of the
# same need), which of those threads the T3 service log shows waiting for input, and the median
# minutes from a need's alert to its answer. It reads the caller's $row, $nlog, $ntlog and $qsvc
# (scorecard.d/quiet.sh), and `card_need_threads <day>` adds the number to $row.

# shellcheck disable=SC2154  # row, nlog, ntlog and qsvc come from scorecard.sh and scorecard.d/quiet.sh

# need_waiting <service log>: the thread ids the log shows in the `waiting_for_input` phase, one per line.
need_waiting() {
  awk '/threadId: / { id = $0; sub(/^[^'\'']*'\''/, "", id); sub(/'\''.*/, "", id) }
    /statePhase: '\''waiting_for_input'\''/ { print id }' "$1"
}

card_need_threads() {
  local day=$1 waiting='[]' have=false
  if [ -r "$qsvc" ]; then
    have=true waiting=$(need_waiting "$qsvc" | jq -Rsc 'split("\n") | map(select(length > 0)) | unique') || sa_tooling "$qsvc: cannot read"
  fi
  row=$(jq -c --arg day "$day" --argjson nl "$nlog" --argjson tl "$ntlog" --argjson w "$waiting" --argjson have "$have" "$sa_jq_norm$sa_jq_iso"'
    def same($x): (.key | norm_repo) == ($x.key | norm_repo) and .action == $x.action;
    def raised: select(.away == true and (.event | IN("alert", "reminder")));
    def asked_for($r): [($tl // [])[] | select(.event == "asked" and same($r) and .at >= $r.at)
      | select(. as $a | [($nl // [])[] | raised | select(same($r) and .at > $r.at and .at <= $a.at)] | length == 0)];
    def median: sort | length as $n | if $n == 0 then null elif $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
    [($nl // [])[] | raised | select(.class == "blocking" and (.at // "" | startswith($day)))] as $raised
    | [$raised[] | select(asked_for(.) | length > 0)] as $reached
    | [$reached[] | asked_for(.)[0].thread] as $ids
    | [($tl // [])[] | select(.event == "answered" and (.at // "" | startswith($day))) | . as $e
        | [($nl // [])[] | select(.event == "alert" and same($e) and .at <= $e.at)] | last | select(. != null)
        | (($e.at | iso_s) - (.at | iso_s)) / 60] as $mins
    | .needs.away = {raised: ($raised | length), reached: ($reached | length),
        service_log: (if $have then [$ids[] | select(. as $i | $w | index($i))] | unique | length else null end),
        unreached: (($raised | length) - ($reached | length)),
        answer_median_minutes: ($mins | median | if . == null then null else (. * 100 | round) / 100 end)}' <<<"$row") \
    || sa_tooling "cannot add the need threads for $day"
}
