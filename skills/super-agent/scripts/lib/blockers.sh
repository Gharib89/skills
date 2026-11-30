# A ticket's GitHub blockers, sourced by `launch`, `reconcile` and `intake`: one read of the
# dependency edges so the three never disagree about when a ticket may start.

# sa_open_blockers <owner/name> <n>: prints a compact JSON array of `owner/name#n`, one per
# OPEN issue GitHub lists in issues/<n>/dependencies/blocked_by (a closed blocker does not
# block); returns nonzero when the read fails or is not a JSON array, so a failed read is
# never "no blockers".
sa_open_blockers() {
  local raw
  raw=$(gh api "repos/$1/issues/$2/dependencies/blocked_by" 2>/dev/null </dev/null) || return 1
  jq -ce 'if type == "array" then [.[] | select(.state == "open") | "\(.repository_url | sub("^.*/repos/"; ""))#\(.number)"] else error("not a list") end' <<<"$raw" 2>/dev/null
}
