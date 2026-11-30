# A ticket's GitHub blockers, sourced by `launch`, `reconcile` and `intake`: one read of the
# dependency edges, so the three agree on when a ship ticket may start (a triage one is
# never held by them).

# sa_open_blockers <owner/name> <n>: prints a compact JSON array of `owner/name#n`, one per
# OPEN issue GitHub lists in issues/<n>/dependencies/blocked_by (a closed blocker does not
# block), across every page of the list; returns nonzero when the read fails, any page is
# not a JSON array, or an element lacks its state, number or repository_url, so a failed or
# partial read is never "no blockers".
sa_open_blockers() {
  local raw
  raw=$(gh api --paginate "repos/$1/issues/$2/dependencies/blocked_by?per_page=100" 2>/dev/null </dev/null) || return 1
  jq -cse 'if length > 0 and all(type == "array") and all(.[][]; (.state | type) == "string" and (.number | type) == "number" and (.repository_url | type) == "string") then add | [.[] | select(.state == "open") | "\(.repository_url | sub("^.*/repos/"; ""))#\(.number)"] else error("not a list") end' <<<"$raw" 2>/dev/null
}
