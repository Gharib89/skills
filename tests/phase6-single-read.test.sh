#!/usr/bin/env bash
# Phase 6 after the create reads the PR once: `open-pr --verify` answers with
# everything `read-pr` reports off its one read, and `reflect` takes the URL that
# answer carries, so it reads no PR (#1656). Driven over the Host fake, whose
# calls log is the count. `SHOW_CALLS=1` prints the log of the sequence.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo; export SHIP_FAKE=$work/fake
g() { git -C "$repo" -c user.name=t -c user.email=t@t "$@"; }
{
  mkdir -p "$SHIP_FAKE"
  git -c init.defaultBranch=main init -q "$repo"
  g remote add origin https://github.com/owner/repo.git
  mkdir -p "$repo/docs/agents" "$repo/.github"
  printf '## Host\n\nHost: github\n\n## PR\n\nTemplate: .github/t.md\n\n## Public surface\n' > "$repo/docs/agents/ship.md"
  printf '## Why the change\n\n## Review\n' > "$repo/.github/t.md"
  g add -A
  g commit -q -m init
  g update-ref refs/remotes/origin/main HEAD
  g symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  g checkout -q -b fix/thing-7
  echo 1 > "$repo/told.sh"; echo 1 > "$repo/untold.sh"
  g add -A
  g commit -q -m work
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }
export SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh XDG_STATE_HOME=$work/state

url=https://github.com/owner/repo/pull/12
body=$'Closes #7\n\n## Why the change\n\nx\n\n## Change outline\n\ntold.sh\n'
mech()  { local m=$1; shift; ( cd "$repo" && bash "$scripts/$m.sh" "$@" 2>/dev/null ); }
calls() { grep -c "^$1"$'\t' "$SHIP_FAKE/calls"; }
reset() {
  rm -rf "$SHIP_FAKE"; mkdir -p "$SHIP_FAKE"; : > "$SHIP_FAKE/calls"
  printf '{"number": 12, "state": "open", "head_sha": "x"}\n' > "$SHIP_FAKE/host_pr_for_branch.1.json"
  jq -n --arg u "$url" --arg b "$body" '{number: 12, url: $u, title: "fix: a thing", body: $b, head_sha: "x",
    head_ref: "fix/thing-7", base_ref: "main", draft: false, state: "open", mergeable: "clean",
    created_at: "2026-11-15T10:00:00Z"}' > "$SHIP_FAKE/host_pr_get.1.json"
  jq -n --arg b "$body" '{body: $b}' > "$SHIP_FAKE/host_pr_create_body.1.json"
  printf '[]\n' > "$SHIP_FAKE/host_issue_comments.1.json"
}

# The sequence as pr-body.md's `Opening it` runs it after the create.
reset
verified=$(mech open-pr 7 --verify); rc=$?
check_rc "the verify exits 0" 0 "$rc"
reflected=$(mech reflect 7 "$(jq -r .url <<<"$verified")"); rc=$?
check_rc "the reflect exits 0" 0 "$rc"
check "the sequence reads the PR once" 1 "$(calls host_pr_get)"
check "and posts the link once" 1 "$(calls host_issue_comment)"
[ -z "${SHOW_CALLS:-}" ] || cut -c1-110 "$SHIP_FAKE/calls"
check "the verify reads back the body the host holds" "$(jq -n --arg b "$body" '$b')" "$(jq .body <<<"$verified")"
check "its headings, what the template still wants, and the unmentioned path" \
  '["Why the change","Change outline"] ["Review"] ["untold.sh"]' \
  "$(jq -r '"\(.headings) \(.missing) \(.outline_missing)"' <<<"$verified")"
check "it carries every field read-pr does, with the same value" "$(mech read-pr 12 | jq -Sc .)" \
  "$(jq -Sc 'del(.branch, .base)' <<<"$verified")"
check "the reflect answers with the PR its URL names" "7 12 $url true true" \
  "$(jq -r '"\(.issue) \(.pr) \(.url) \(.reflected) \(.posted)"' <<<"$reflected")"

# The link already there is the same success, with nothing written.
reset
jq -n --arg b "PR: $url" '[{author: "me", body: $b, created_at: "2026-11-15T10:01:00Z"}]' > "$SHIP_FAKE/host_issue_comments.1.json"
out=$(mech reflect 7 "$url"); rc=$?
check_rc "an already reflected link exits 0" 0 "$rc"
check "and is reported as reflected, not posted" 'true false' "$(jq -r '"\(.reflected) \(.posted)"' <<<"$out")"
check "with no comment written" 0 "$(calls host_issue_comment)"

# A number still works, at the cost of the read that finds its URL.
reset
check "a PR number reflects the URL the host gives" "$url 1" \
  "$(mech reflect 7 12 | jq -r .url) $(calls host_pr_get)"

# The Azure DevOps PR URL has another path.
reset
ado=https://dev.azure.com/org/my%20proj/_git/repo/pullrequest/12
check "an Azure DevOps PR URL is taken" "12 $ado" "$(mech reflect 7 "$ado" | jq -r '"\(.pr) \(.url)"')"

# Anything that is no PR URL would be posted as if it were one.
for bad in "https://github.com/owner/repo/pull/" "https://github.com/owner/repo/issues/12" \
  "$url#issuecomment-1" "pull/12" "$url x" "none"; do
  reset
  out=$(mech reflect 7 "$bad"); rc=$?
  check_rc "refused: $bad" 2 "$rc"
  check "for its shape: $bad" "usage: reflect <issue> <pr|url>" "$(jq -r .error <<<"$out")"
  check "and nothing posted" 0 "$(calls host_issue_comment)"
done

finish
