# Codex review rules shared by `review-check` and the scorecard's weekly review, as jq
# defs a script prepends to its filter.
#
#   diff_size        on a PR's changed lines (additions + deletions): `large` from 270, else
#                    `small`; review-check.sh's header says why 270
#   codex_login      the Codex reviewer's GitHub login; super-agent reads no ship profile, so
#                    this is the one place it is named
#   norm             a login lowercased, with any `[bot]` suffix dropped: REST says
#                    `chatgpt-codex-connector[bot]`, GraphQL `chatgpt-codex-connector`
#   first_prose_line, is_clean  on a comment: its first non-blank line that is no whole-line
#                    `<!-- ... -->` marker, and whether that line is Codex's clean round
#
# norm, first_prose_line and is_clean are ship-run's (its scripts/lib/jq.sh), copied
# verbatim: super-agent installs to ~/.claude/skills while ship-run installs per repo, so
# neither can source the other. tests/super-agent-scorecard-landed.test.sh fails when the
# copies drift. `Didn.t` stands for `Didn't`: a single-quoted string cannot hold the apostrophe.
# shellcheck disable=SC2034  # read by the scripts that source _lib.sh
sa_jq_codex='def diff_size: if . >= 270 then "large" else "small" end;
  def codex_login: "chatgpt-codex-connector[bot]";
  def norm: ascii_downcase | sub("\\[bot\\]$"; "");
  def first_prose_line: [(.body // "") | splits("\n") | sub("^\\s+"; "") | sub("\\s+$"; "")
    | select(. != "" and (test("^<!--(?:(?!-->).)*-->$") | not))] | first // "";
  def is_clean: first_prose_line | test("^Codex Review: Didn.t find any major issues");'
