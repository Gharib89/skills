#!/usr/bin/env bash
# live-run-ship: the fixture host's reads and the reset that closes a run's issue, PRs and branches. Sourced by ../live-run-ship.sh, never run.
# shellcheck disable=SC2154 # variables the sourcing script sets and reads
open_prs() { # -> [{number, body, head}], every page
  gh api --paginate "repos/$repo/pulls?state=open&per_page=100" \
    --jq '.[] | {number, body, head: .head.ref}' | jq -s .
}
# A PR is the run's when its head is a Ship branch, `<type>/<slug>-<issue>`, or
# its body closes the issue. Returns 2 when a read fails, so no caller takes a
# failed read for "not the run's".
run_prs() { # <open_prs json> -> `<number> <head>` per line
  local i=0 rc
  while [ "$i" -lt "$(jq length <<<"$1")" ]; do
    jq -e --argjson i "$i" --arg s "-$issue" '.[$i].head | endswith($s)' <<<"$1" >/dev/null
    rc=$?
    if [ "$rc" -eq 1 ]; then
      ship_body_closes "$(jq -r --argjson i "$i" '.[$i].body // ""' <<<"$1")" "$issue"
      rc=$?
    fi
    case $rc in
      0) jq -r --argjson i "$i" '"\(.[$i].number) \(.[$i].head)"' <<<"$1" ;;
      1) ;;
      *) echo 'run_prs: a PR read failed' >&2; return 2 ;;
    esac
    i=$(( i + 1 ))
  done
}
# The open PRs whose body closes the issue, read the way Ship reads it. Returns
# 2 when a body cannot be judged.
closing_prs() { # <open_prs json> -> one number per line
  local n
  for n in $(jq -r '.[].number' <<<"$1"); do
    ship_body_closes "$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .body // ""' <<<"$1")" "$issue"
    case $? in 0) echo "$n" ;; 1) ;; *) return 2 ;; esac
  done
}
# The run's branches: a Ship branch by its suffix, or the head of a PR the run
# opened, which a body match finds whatever its name.
run_branches() { # -> one branch name per line
  local names b
  names=$(gh api --paginate "repos/$repo/branches?per_page=100" --jq '.[].name') || return 2
  for b in $names; do
    case $b in
      *"-$issue") echo "$b" ;;
      *) case " $run_heads " in *" $b "*) echo "$b" ;; esac ;;
    esac
  done
}

# The open issue carrying this invocation's marker, or nothing. The list holds PRs
# too: 100 is past the issue and PR of every attempt the paths can run beside it.
# Returns 2 when the read fails, which is not "no such issue".
marked_issue() {
  local list
  list=$(gh api "repos/$repo/issues?state=open&sort=created&direction=desc&per_page=100") || return 2
  jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1 || return 2
  jq -r --arg m "$mark" '[.[] | select(.pull_request == null and ((.body // "") | contains($m)))][0].number // empty' \
    <<<"$list" || return 2
}

# Close the run's issue and PRs and delete its branches. A read, close or delete
# that fails is said on stderr and returns 2: on the EXIT-trap path no read-back
# follows, so this is the only report a tooling exit or a Ctrl-C leaves.
reset_host() {
  # A signal can land while the create's response is in flight: the issue may
  # exist with its number unknown, so look for it by the marker.
  if [ -z "$issue" ] && [ -n "$mark" ]; then
    issue=$(marked_issue) || { echo "cleanup: unverified, the issue could not be re-read" >&2; return 2; }
  fi
  [ -n "$issue" ] || return 0
  local prs mine n h b branches rc=0
  if prs=$(open_prs) && mine=$(run_prs "$prs"); then
    while read -r n h; do
      [ -n "$n" ] || continue
      gh api -X PATCH "repos/$repo/pulls/$n" -f state=closed >/dev/null \
        || { echo "cleanup: PR #$n not closed" >&2; rc=2; }
      run_heads="$run_heads $h"
    done <<<"$mine"
  else
    echo "cleanup: unverified, the open PRs could not be read" >&2; rc=2
  fi
  if branches=$(run_branches); then
    # The branch is URI-encoded: a `#` in it would otherwise address another ref.
    for b in $branches; do
      gh api -X DELETE "repos/$repo/git/refs/heads/$(jq -rn --arg b "$b" '$b | @uri')" >/dev/null \
        || { echo "cleanup: branch $b not deleted" >&2; rc=2; }
    done
  else
    echo "cleanup: unverified, the branches could not be read" >&2; rc=2
  fi
  gh api -X PATCH "repos/$repo/issues/$issue" -f state=closed -f state_reason=not_planned >/dev/null \
    || { echo "cleanup: issue #$issue not closed" >&2; rc=2; }
  reset_main || rc=2
  return "$rc"
}

# The audit path merges into main (live-run-ship.d/audit.sh): puts it back on the
# seed. seed_sha stays set where that fails, so the next call tries again.
reset_main() {
  [ -n "$seed_sha" ] || return 0
  if gh api -X PATCH "repos/$repo/git/refs/heads/main" -f sha="$seed_sha" -F force=true >/dev/null; then
    seed_sha=""
  else
    echo "cleanup: main not put back on the seed" >&2; return 2
  fi
}

file_issue() { # <path> <attempt> <title> <body>: sets issue
  # A marker unique to this attempt, so a re-read finds this run's issue and
  # never another run's with the same title.
  mark="<!-- live-run: $run_id-$1-$2 -->"
  issue=$(gh api "repos/$repo/issues" -f title="$3" -f 'labels[]=ready-for-agent' -f body="$mark
$4" --jq .number) || issue=""
  # A create whose response was lost may still have landed: re-read the newest
  # open issues for its marker before calling the create failed, so cleanup can
  # close it.
  if [ -z "$issue" ]; then
    issue=$(marked_issue) || unavailable "the issue create on $repo failed and its re-read failed too"
  fi
  [ -n "$issue" ] || unavailable "cannot file the issue on $repo"
}
