# Reading a reconcile answer, sourced by `_lib.sh`: whether it is news (one jq
# definition the wake command and the watcher share, so both wake on the same answers), its
# JSON line and text section, and the no-change line the scorecard counts.
# `changed($held; $window_stalls)` for a reconcile answer: it holds a changed row or an
# owed action. That is a status block or a raised need, a stage that moved, or a list
# that is not empty, bar `entries`, `at_rest` and `ready`: a ready waiting row stays
# ready on every answer until it launches, so it is no news. An error of an entry the
# ledger holds (`$held`, its keys) is carried by its `escalate` row, and a stall the
# stall window counted (`stalled` reason `stall-window`) counts only with
# `$window_stalls` true: below the cap it moves no row, and at the cap its `escalate`
# row does. Needs sa_jq_norm.
# shellcheck disable=SC2034  # read by wake.sh and watch.sh
sa_jq_changed='def changed($held; $window_stalls):
  (.errors |= map(select(.key as $k | $held | map(norm_repo) | index($k | norm_repo) | not))
   | if $window_stalls then . else .stalled |= map(select(.reason != "stall-window")) end) as $s
  | ([$s | to_entries[] | select(.key | IN("ledger", "checked", "entries", "at_rest", "ready") | not) | .value
      | select(type == "array" and length > 0)] | length > 0)
    or ([$s.entries[] | select(.from != .stage)] | length > 0)
    or $s.status.block != "" or (($s.status.raised // []) | length > 0);'

# The no-change line exactly as status.sh prints it, for the scorecard to count: its
# counts in status.sh's order (needs, running, waiting), each above zero.
# shellcheck disable=SC2034  # read by scorecard.sh
sa_no_change_re='^No change(: ([1-9][0-9]* needs you(, [1-9][0-9]* running)?(, [1-9][0-9]* waiting)?|[1-9][0-9]* running(, [1-9][0-9]* waiting)?|[1-9][0-9]* waiting))?$'

# sa_answer <answer>: split a reconcile answer into `summary`, its JSON line, and
# `text`, the text section after it (empty when it printed none).
# shellcheck disable=SC2034  # summary and text are read by the caller
sa_answer() {
  summary=${1%%$'\n'*}
  case $1 in *$'\n'*) text=${1#*$'\n'} ;; *) text='' ;; esac
}

# sa_held <ledger>: the keys of the entries the ledger holds, `changed`'s $held; []
# when the ledger cannot be read, so an entry's error then counts as news.
sa_held() {
  local h
  h=$(jq -c '(.entries // {}) | keys' "$1" 2>/dev/null) && printf '%s\n' "$h" || printf '[]\n'
}
