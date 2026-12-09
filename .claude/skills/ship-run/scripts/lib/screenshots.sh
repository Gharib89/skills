# shellcheck shell=bash
# Screenshots of a change, hosted on the orphan branch `ship-screenshots` under
# `<pr>/<head>/<name>.png` (ADR 0026). Sourced through _lib.sh; `screenshots`
# is the mechanic, and `merge` prunes through ship_screenshots_prune.
#
# Every write builds a commit from a throwaway index (GIT_INDEX_FILE), so no
# checkout, branch or ref of this clone changes: the PR branch never carries a
# PNG, and the worktree under review is left as it was. A push is
# non-forced, so two runs adding sets at once cannot drop each other's: the
# loser re-reads the tip and builds again, up to three attempts. Each commit's
# subject is `ship-screenshots: <pr> <head>`, which is how prune tells the
# newest head of a PR from the older ones.

SHIP_SCREENSHOTS_BRANCH=ship-screenshots

# ship_screenshots_tip: the branch's tip on origin, fetched into FETCH_HEAD, on
# stdout; empty when origin has no such branch. Returns 1 when origin cannot be
# read, which is no answer about the branch.
ship_screenshots_tip() {
  local ref=refs/heads/$SHIP_SCREENSHOTS_BRANCH listed
  listed=$(git ls-remote origin "$ref") || return 1
  [ -n "$listed" ] || return 0
  git fetch -q origin "$ref" 2>/dev/null || return 1
  git rev-parse -q --verify 'FETCH_HEAD^{commit}'
}

# ship_screenshots_commit <tip> <subject> <index-edit> [<arg>...]: build a
# commit on <tip> (none when empty) whose tree is <tip>'s with the edit applied,
# the edit a function run with GIT_INDEX_FILE set to a scratch index, and print
# its id.
ship_screenshots_commit() {
  local tip=$1 subject=$2 edit=$3 idx tree rc=0
  shift 3
  idx=$(mktemp) || return 1
  trap 'rm -f "$idx"; trap - RETURN' RETURN
  # git reads an empty file as a corrupt index, so start from none.
  rm -f "$idx"
  {
    if [ -n "$tip" ]; then GIT_INDEX_FILE=$idx git read-tree "$tip"
    else GIT_INDEX_FILE=$idx git read-tree --empty; fi \
      && GIT_INDEX_FILE=$idx "$edit" "$@" \
      && tree=$(GIT_INDEX_FILE=$idx git write-tree) \
      && git commit-tree "$tree" ${tip:+-p "$tip"} -m "$subject"
  } || rc=1
  return "$rc"
}

# ship_screenshots_publish <subject> <index-edit> [<arg>...]: commit the edit on
# the current tip and push it, retrying on a fresh tip when another push won.
# Sets SS_COMMIT. Returns 1 after three failed attempts.
ship_screenshots_publish() {
  local subject=$1 attempt tip
  shift
  for attempt in 1 2 3; do
    tip=$(ship_screenshots_tip) || continue
    SS_COMMIT=$(ship_screenshots_commit "$tip" "$subject" "$@") || return 1
    git push -q origin "$SS_COMMIT:refs/heads/$SHIP_SCREENSHOTS_BRANCH" 2>/dev/null && return 0
    echo "screenshots: push attempt $attempt lost to another push; retrying on the new tip" >&2
  done
  return 1
}

_ship_screenshots_drop() { # <path>...: index edit, remove each path's entries
  git rm -r -q --cached --ignore-unmatch -- "$@"
}

# ship_screenshots_prune <pr>: remove every `<pr>/<head>/` folder but the one
# the PR's latest commit on the branch added, the newest head's set, kept for
# good because the merged body links to it. Sets SS_KEPT (empty when the PR has
# no set) and SS_PRUNED (a JSON array of heads). A host other than GitHub has
# no branch to prune. Returns 1 when origin cannot be read or the push fails.
ship_screenshots_prune() {
  local pr=$1 tip subject h
  local -a drop=()
  SS_KEPT=""; SS_PRUNED='[]'
  [ "${SHIP_HOST:-}" = github ] || return 0
  tip=$(ship_screenshots_tip) || return 1
  [ -n "$tip" ] || return 0
  subject=$(git log -1 --format=%s "$tip" -- "$pr/") || return 1
  SS_KEPT=$(awk '{print $3}' <<<"$subject")
  [ -n "$SS_KEPT" ] || return 0
  while IFS= read -r h; do
    h=${h#"$pr/"}
    [ -z "$h" ] || [ "$h" = "$SS_KEPT" ] || drop+=("$h")
  done < <(git ls-tree --name-only "$tip" "$pr/")
  [ ${#drop[@]} -gt 0 ] || return 0
  ship_screenshots_publish "ship-screenshots: $pr $SS_KEPT prune" _ship_screenshots_drop "${drop[@]/#/$pr/}" || return 1
  # shellcheck disable=SC2034 # read by the caller, screenshots and merge
  SS_PRUNED=$(printf '%s\n' "${drop[@]}" | jq -Rsc 'split("\n") | map(select(. != ""))')
}
