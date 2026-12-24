#!/usr/bin/env bash
# host_issue_linked_prs on GitHub: which cross-referenced PRs claim to close an
# issue (#1738). The timeline lists rows of other repos too, and an answer's row
# carries a number alone, so only this repo's PR is ever `closing`. `api` is
# stubbed with the host's own rows and applies each call's --jq filter; no case
# here reaches a host.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
# The adapter reads these at source time; no call in this file reaches a host.
SHIP_HOST=github SHIP_OWNER=owner SHIP_REPO=repo SHIP_REPO_SLUG=owner/repo
source skills/ship-run/scripts/_lib.sh
source skills/ship-run/scripts/host/github.sh

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
api() { # <path> [--paginate] --jq <filter>
  case $1 in
    repos/owner/repo) [ -f "$work/repo" ] && jq -r "${@: -1}" "$work/repo" ;;
    */timeline) jq -c "${@: -1}" "$work/timeline" ;;
    *) return 1 ;;
  esac
}
row() { # <repo> <number> <body>
  jq -n --arg r "$1" --argjson n "$2" --arg b "$3" '{event: "cross-referenced", source: {issue: {number: $n, state: "open",
    body: $b, repository: {full_name: $r}, pull_request: {merged_at: null}}}}'
}
linked() { jq -s . > "$work/timeline"; host_issue_linked_prs 74 | jq -c .; }
printf '{"full_name": "Owner/Repo"}' > "$work/repo"

check "a PR of this repo with the colon form is closing" '{"closing":[{"number":9,"state":"open"}],"mentions":[]}' \
  "$(row Owner/Repo 9 'Closes: #74' | linked)"
check "a PR of another repo is a mention, whatever its body says" \
  '{"closing":[],"mentions":[{"number":8,"kind":"pr","state":"open"},{"number":9,"kind":"pr","state":"open"}]}' \
  "$({ row other/repo 8 'Closes #74'; row other/repo 9 'Closes owner/repo#74'; } | linked)"
check "another repo's PR of the same number hides no PR of this repo" \
  '{"closing":[{"number":9,"state":"open"}],"mentions":[{"number":9,"kind":"pr","state":"open"}]}' \
  "$({ row other/repo 9 'Closes owner/repo#74'; row Owner/Repo 9 'Closes #74'; } | linked)"
rm "$work/repo"
row Owner/Repo 9 'Closes #74' | jq -s . > "$work/timeline"
host_issue_linked_prs 74 >/dev/null 2>&1; rc=$?
check_rc "an unread repo name is no answer" 1 "$rc"

finish
