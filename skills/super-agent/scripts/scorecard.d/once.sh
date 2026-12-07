# The `review --once` arm of `scorecard`, sourced by it: the morning report's weekly
# review step, run on every fire whether or not a handover follows. It reviews the
# last full week unless the mark `scorecard-reviewed` beside the ledger already holds
# it, records each row as a ledger need (`task:review-<week>-<n>`, reason `scorecard`,
# the row as its why), then writes the mark: written only after every row is a need,
# so a failed step runs again on the next fire. It reads the caller's $cmd, $week,
# $from, $usage, $ledger, $targets and $dir, and exits.

# shellcheck disable=SC2154  # cmd, week, from, usage, ledger, targets and dir come from scorecard.sh
# It reviews the last full week alone.
{ [ "$cmd" = review ] && [ -z "$week$from" ]; } || sa_tooling "$usage"
week=$(last_full_week) mark="$dir/scorecard-reviewed"
[ "$(cat "$mark" 2>/dev/null)" != "$week" ] || { echo null; exit 0; }
review=$(bash "$(dirname "${BASH_SOURCE[0]}")/../scorecard.sh" review --ledger "$ledger" --week "$week" --targets "$targets") || { printf '%s\n' "$review"; exit 2; }
n=0
while IFS= read -r line; do
  n=$((n + 1))
  bash "$(dirname "${BASH_SOURCE[0]}")/../ledger.sh" --ledger "$ledger" need "task:review-$week-$n" \
    --action "Read task:review-$week-$n scorecard row" --reason scorecard --why "$line" \
    --option 'Look into it: fix the miss in a script or the fleet file' --option 'Dismiss it: clear the need' >/dev/null \
    || sa_tooling "cannot record the review row task:review-$week-$n as a need"
done < <(jq -r '.needs[]' <<<"$review")
printf '%s\n' "$week" > "$mark" || sa_tooling "cannot write $mark"
printf '%s\n' "$review"; exit 0
