#!/usr/bin/env bash
# poll-pr's flag guard: what its usage line offers, and what a flag given no
# value answers. Every case here is malformed, so the guard answers before
# `ship_load_host` and nothing reaches a host.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

m=skills/ship-run/scripts/poll-pr.sh
usage="usage: poll-pr <pr> [--reviewer <name> [--since <iso>, default the latest request of that reviewer on the host], whose workflow run or native status, under a comment transport, holds the window open past --timeout, to 1800s after that request, or after the window start without one] [--ci-pending-ok, with --reviewer: a landed round ends the poll while checks are pending] [--brief, or --brief --full <id>[,<id>]|open to read those rounds or threads whole] [--sha <sha>, the head to wait for, default the local HEAD when on the PR head branch, else none; a window closing first is done: false] [--timeout <s>] [--interval <s>] [--cursor <c>, the cursor a status: pending answer carried, to resume its window; no --since or --timeout; a call holds the tool at most 540s]"

err() { bash "$m" "$@" 2>/dev/null | jq -r '.error'; }
rc()  { bash "$m" "$@" >/dev/null 2>&1; echo $?; }

check "the usage line offers --full" "$usage" "$(err)"

# --brief takes no value, so the only way it can be malformed is the missing
# positional every mechanic answers the same way.
check "the usage line offers --brief" "$usage" "$(err --brief)"
check_rc "--brief without a pr is tooling" 2 "$(rc --brief)"

check "--full with no value is the usage error" "$usage" "$(err 1 --full)"
check_rc "--full with no value is tooling" 2 "$(rc 1 --full)"

# Without this guard --full would read --timeout as its id and start a poll.
check "--full given a flag as its value is the usage error" "$usage" "$(err 1 --full --timeout)"
check_rc "--full given a flag as its value is tooling" 2 "$(rc 1 --full --timeout)"

# The flags the Reviewer by name replaced are unknown now, so a caller still
# passing them is told rather than polled with a login nobody derived.
check "--await-review is an unknown flag" 'unknown flag: --await-review' "$(err 1 --await-review 'bot[bot]')"
check "--await-run is an unknown flag" 'unknown flag: --await-run' "$(err 1 --await-run review.yml)"
check "--reviewer with no value is the usage error" "$usage" "$(err 1 --reviewer)"
check "--reviewer given a flag as its value is the usage error" "$usage" "$(err 1 --reviewer --brief)"
check "--since without --reviewer is refused" '--since needs --reviewer' "$(err 1 --since 2026-09-17T11:58:00Z)"

# `--full` names the rows the brief returns whole. Given without `--brief` it
# named rows in the full shape, which already carries every body: a run reading
# `.rounds[0].body` off that answer got null three times in /ship 205, with no
# error to say the pair was wrong.
check "--full without --brief is refused" "--full needs --brief; $usage" "$(err 1 --full 11)"
check_rc "--full without --brief is tooling" 2 "$(rc 1 --full 11)"
check "an unknown flag is still named" 'unknown flag: --whole' "$(err 1 --whole 7)"

finish
