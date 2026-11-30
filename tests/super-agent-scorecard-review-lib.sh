# Shared by super-agent's `scorecard review` tests (super-agent-scorecard-review.test.sh
# and super-agent-scorecard-workdays.test.sh), sourced after tests/lib.sh and
# super-agent-launch-lib.sh: the paths, the targets, the row and log line builders and the `review` call.
# shellcheck disable=SC2034,SC2154  # sc and card are read by the tests; tmp, s and led come from the libs
export HOME=$tmp/home CLAUDE_CONFIG_DIR='' T3CODE_THREAD_ID=''
sc=$s/scorecard.sh
card=$(dirname "$led")/scorecard.jsonl
bash "$s/ledger.sh" --ledger "$led" self th-own >/dev/null

# --- the weekly review over a full week ----------------------------------------
cat > "$tmp/targets.json" <<'JSON'
{"needs.alerted_twice": {"max": 0}, "timer.worst_minutes": {"max": 15}}
JSON
rowfor() { # <day> <alerted twice> <worst minutes> <watch blocks or "">
  jq -cn --arg d "$1" --argjson n "$2" --argjson m "$3" --arg b "${4:-}" \
    '{day: $d, messages: {count: 500}, needs: {alerted_twice: $n}, timer: {worst_minutes: $m},
      guards: (if $b == "" then null else {watch: {blocks: ($b | tonumber), passes: 0}} end)}'
}
week() { # the week of 9 to 15 Nov, with the given alerted-twice count on its Wednesday
  for d in 09 10 11 12 13 14 15; do rowfor "2026-11-$d" "$([ "$d" = 11 ] && echo "$1" || echo 0)" 10 "${2:-}"; done
}
V() { SA_NOW=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601') bash "$sc" review --ledger "$led" --targets "$tmp/targets.json" "$@"; }
# The review against the Codex targets each test writes to $tmp/cx.json.
CV() { SA_NOW=$(jq -n '"2026-11-18T08:00:00Z" | fromdateiso8601') bash "$sc" review --ledger "$led" --targets "$tmp/cx.json"; }
ck() { # <at> <repo> <pr> <size> <verdict>: one line of review-checks.jsonl
  jq -cn --arg at "$1" --arg r "$2" --argjson pr "$3" --arg sz "$4" --arg v "$5" \
    '{at: $at, repo: $r, pr: $pr, lines: (if $sz == "large" then 300 else 100 end), size: $sz, instance: "cx", verdict: $v, step: "x", reason: "x"}'
}
