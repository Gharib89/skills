# An entry's PR through `gh` REST, sourced by _lib.sh: `sa_observe` reads it after the
# thread, and `watch` alone for an owner-run entry or one on a machine it cannot read.

# sa_pr_of <entry>: the entry's PR, found by its branch through `gh` REST, as
# {number, state} in $pr_obs, `state` one of none, open, merged, closed. An entry
# with no repo or no branch (a `task` entry) has no PR: state none. A PR that closed
# before the entry's `launched_at` reads as none too: ship names a branch
# `<type>/<slug>-<n>`, so a ticket launched again reuses an earlier run's branch and
# would find that run's PR. The rule reads `closed_at`, not `created_at`, because
# `rethread` and `adopt` reset `launched_at` while the PR they continue stays open.
# A remote entry (an `environment_id`) also carries `checks` for its head commit, `none` (no check
# run yet), `pending` or `done`, since `watch` wakes a remote entry whose machine it cannot read on GitHub alone.
# On failure it returns 1 with $obs_kind `pr-unreadable` and $obs_detail.
# shellcheck disable=SC2034  # pr_obs, obs_kind and obs_detail are read by the callers
sa_pr_of() {
  local repo branch list pr sha runs checks
  repo=$(jq -r '.repo // ""' <<<"$1") branch=$(jq -r '.branch // ""' <<<"$1")
  if [ -z "$repo" ] || [ -z "$branch" ]; then pr_obs='{"number":null,"state":"none"}'; return 0; fi
  # A one-off failed read, with the next one fine, was measured on 2026-11-06,
  # so the read is tried twice before the PR is called unreadable.
  for _ in 1 2; do
    # paged: per_page=1 sorted newest first: only the branch's latest PR is wanted
    list=$(gh api "repos/$repo/pulls?head=${repo%%/*}:$(sa_uri "$branch")&state=all&sort=created&direction=desc&per_page=1" 2>/dev/null </dev/null) \
      || list=''
    jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1 && break
    sleep 1
  done
  # Only the fields read below go on: the whole PR, its body included, can pass the 128 KiB
  # Linux allows one argument (MAX_ARG_STRLEN).
  # shellcheck disable=SC2154  # sa_jq_iso is set in _lib.sh, which sources this file
  pr=$(jq -c --arg l "$(jq -r '.launched_at // ""' <<<"$1")" "$sa_jq_iso"'
    if type == "array" then .[0] else error("not a list") end
    | ($l | iso_s) as $at | (.closed_at // null | if . == null then null else iso_s end) as $ct
    | if . == null or ($at != null and $ct != null and $ct < $at) then null
      else {number, state, merged_at, head: {sha: .head.sha}} end' <<<"$list" 2>/dev/null) || pr=''
  if [ -z "$pr" ]; then
    obs_kind='pr-unreadable' obs_detail=$(jq -cn --arg r "$repo" --arg b "$branch" '{repo: $r, branch: $b}'); return 1
  fi
  pr_obs=$(jq -cn --argjson pr "$pr" 'if $pr == null then {number: null, state: "none"}
    else {number: $pr.number, state: (if $pr.merged_at != null then "merged"
      elif $pr.state == "closed" then "closed" else "open" end)}
      + (if $pr.merged_at != null then {merged_at: $pr.merged_at} else {} end) end')
  [ -n "$(jq -r '.environment_id // empty' <<<"$1")" ] || return 0
  checks=none
  sha=$(jq -r '.head.sha // empty' <<<"$pr")
  if [ "$(jq -r .state <<<"$pr_obs")" = open ] && [ -n "$sha" ]; then
    runs=$(gh api "repos/$repo/commits/$sha/check-runs?per_page=100" 2>/dev/null </dev/null) || runs=''
    if ! jq -e '(.check_runs | type) == "array" and (.check_runs | length) < 100' <<<"$runs" >/dev/null 2>&1; then
      obs_kind='pr-unreadable' obs_detail=$(jq -cn --arg r "$repo" --arg s "$sha" '{repo: $r, checks_of: $s}'); return 1
    fi
    checks=$(jq -r 'if (.check_runs | length) == 0 then "none" elif any(.check_runs[]; .status != "completed") then "pending" else "done" end' <<<"$runs")
  fi
  pr_obs=$(jq -c --arg c "$checks" --arg h "$sha" '. + {checks: $c, head: $h}' <<<"$pr_obs")
}
