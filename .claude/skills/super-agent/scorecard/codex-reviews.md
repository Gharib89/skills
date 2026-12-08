# Codex reviews (scorecard)

Part of the [scorecard](README.md): what the `codex_reviews` numbers count.


`review-check` (a ship profile's `Quota-check:` for Codex) logs each decision as
one line of `review-checks.jsonl`, beside the ledger: {at, repo, pr, lines, size
(`large` or `small`, as `review-check` sizes it), instance, verdict (`request`,
`skip` or `unchecked`), step, reason}. The weekly review reads the
`codex_reviews` numbers from it, `quota.jsonl` and the ledger's `review_limits`;
`landed` alone reads the host. With no log yet each logged number is `null`; a
line that is not JSON exits 2 naming the file.

- **`read_share`**: `{large, small}`, the share (0 to 1) of the week's distinct
  `repo#pr` decisions whose verdict was `request`, by size, the last decision on
  a PR counting and `unchecked` ones left out; `null` for a size with no PR.
- **`landed`**: `{large, small}`, the share (0 to 1, rounded to 3 decimals) of
  the PRs merged in the week on which Codex landed a round, by the size
  `review-check` uses. A round landed when the PR holds a review by Codex's
  login (findings) or a comment by it whose first prose line is `Codex Review:
  Didn't find any major issues` (a clean round, which posts no review); its
  status and refusal comments are no round. The repos read are those the
  ledger's entries, its archive rows updated in or after the week, and the
  week's `review-checks.jsonl` lines name, one GitHub search per repo through
  `gh`, reading each PR's first 100 reviews and comments: a PR merged in the
  week with more and no round among them is a failed read, and so is a search
  matching more PRs than it returns (GitHub's search stops at 1,000). `null` for
  a size with no merged PR, and `null` whole when no repo is named or any repo's
  read fails, so a failed read never reads as 0; a failed read names its repo
  and reason on stderr. It differs from `read_share`: `read_share` counts the
  requests the check let through, per PR it checked, and `landed` counts the
  rounds that reached a merged PR, whether or not the check ran.
- **`weekly_unused`**: for each weekly window of a codex instance that ended in
  the week (the window rule of Quota balance in the
  [README](README.md#quota-balance)), `{instance, unused}`, the
  points of its weekly quota left, `remaining` times 100, rounded. Target
  under 30 (`max` 29): one row names the window with the most left.
- **`refused_after_pass`**: how many of the ledger's open `review_limits` rows
  for reviewer `codex`, whose `since` is in the week, follow a `request`
  decision in that repo in `review-checks.jsonl` made earlier that same week. A
  row `ledger unlimit` already cleared is not seen, so the count is a lower
  bound. Target 0: one row names
  the repos.
