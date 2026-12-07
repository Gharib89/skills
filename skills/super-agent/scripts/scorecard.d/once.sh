# The `review --once` arm of `scorecard`, sourced by it: the morning report's weekly
# review step, run on every fire whether or not a handover follows. It reviews the
# last full week unless the mark `scorecard-reviewed` beside the ledger already
# holds it, records each line of the review's `needs` as a ledger need
# (`task:review-<week>-<n>`, reason `scorecard`, the line as its why), then writes
# the mark: written only after every line is a need, so a failed step runs again
# on the next fire. It reads the caller's $cmd, $week, $from, $usage, $ledger,
# $targets and $dir, and exits.

# shellcheck disable=SC2154  # cmd, week, from, usage, ledger, targets and dir come from scorecard.sh
# It reviews the last full week alone.
{ [ "$cmd" = review ] && [ -z "$week$from" ]; } || sa_tooling "$usage"
week=$(last_full_week) mark="$dir/scorecard-reviewed"
[ "$(cat "$mark" 2>/dev/null)" != "$week" ] || { echo null; exit 0; }
review=$(bash "$(dirname "${BASH_SOURCE[0]}")/../scorecard.sh" review --ledger "$ledger" --week "$week" --targets "$targets") \
  || { [ -z "$review" ] || { printf '%s\n' "$review"; exit 2; }; sa_tooling "the review failed"; }
# A row can hold a newline (an untold call's raw command): each row is one need, flattened.
lines=$(jq -r '.needs[] | gsub("\\s*\\n\\s*"; " ")' <<<"$review" 2>/dev/null) || sa_tooling "the review answer holds no needs list"
n=0
while IFS= read -r line; do
  [ -n "$line" ] || continue
  n=$((n + 1))
  bash "$(dirname "${BASH_SOURCE[0]}")/../ledger.sh" --ledger "$ledger" need "task:review-$week-$n" \
    --action "Read task:review-$week-$n scorecard finding" --reason scorecard --why "$line" \
    --option 'Look into it: fix it in a script, the fleet file or the targets' --option 'Dismiss it: clear the need' >/dev/null \
    || sa_tooling "cannot record the review line task:review-$week-$n as a need"
done <<<"$lines"
printf '%s\n' "$week" > "$mark" || sa_tooling "cannot write $mark"
printf '%s\n' "$review"; exit 0
