# The `take` and `trial` arms of `second-view`, sourced by it: what the owner took from a view,
# and the trial table's summary. They read the caller's $usage, $table, $point, $view and the
# helpers `second-view.sh` defines.

# shellcheck disable=SC2154  # usage, table, point, view and sv_jq come from second-view.sh and _lib.sh

# sv_take: records that the owner took <point> from a view, when the view is in the trial and the
# point is not already taken (a repeated take would count one point twice in the trial).
sv_take() {
  local tbl v
  [ -n "$point" ] || sa_tooling "$usage"
  tbl=$(sv_table)
  v=$(jq -c --arg n "$view" '[.[] | select(.event == "view")] | (if $n == "" then last else first(.[] | select(.view == ($n | tonumber)), null) end)' <<<"$tbl") || sa_tooling "$table: cannot read the views"
  { [ -n "$v" ] && [ "$v" != null ]; } || sa_fail "no second view${view:+ $view} in $table"
  # read-checked: $v is a view line, checked non-empty above
  jq -e --arg p "$point" '.ids | has($p)' <<<"$v" >/dev/null || sa_fail "$point is not a point of view $(jq -r .view <<<"$v")"
  # read-checked: $v is a view line, checked non-empty above
  if jq -e '.trial | not' <<<"$v" >/dev/null; then
    jq -cn '{recorded: false, reason: "not in the trial"}'
    return 0
  fi
  # read-checked: $v is a view line, checked non-empty above
  if jq -e --arg p "$point" --argjson n "$(jq .view <<<"$v")" 'any(.[]; .event == "taken" and .view == $n and .point == $p)' <<<"$tbl" >/dev/null; then
    jq -cn '{recorded: false, reason: "already taken"}'
    return 0
  fi
  v=$(jq -c --arg p "$point" --arg at "$(sv_at)" '{at: $at, event: "taken", view: .view, point: $p, section: .ids[$p]}' <<<"$v")
  sv_append "$v"
  jq -c '{recorded: true, view, point, section}' <<<"$v"
}

# sv_trial: the trial's views with what was taken from each, and whether it has ended.
sv_trial() {
  local tbl
  tbl=$(sv_table)
  jq -c --argjson now "$(sa_now_s)" "$sv_jq"'. as $t | {views: [trial_views[] | .view as $n
      | {view, key, at, points, spent, taken: ([$t[] | select(.event == "taken" and .view == $n)] | group_by(.section) | map({(.[0].section): length}) | add // {})}],
    ended: trial_ended($now)}' <<<"$tbl" || sa_tooling "$table: cannot read the trial"
}
