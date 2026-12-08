#!/usr/bin/env bash
# `preflight --audit <pr>` admits an Audit run (ADR 0025): attended only and
# keyed on a PR, never an issue, so `--unattended`, an issue number and `none`
# (a task-spec run) beside it are each refused, naming why. An open PR is
# admitted with its slug, branch, head and base; a PR that is not open, or does
# not read, is `not auditable: <detail>`. No issue is read and no claim reason
# is raised: the contributor's run holds the issue. Read through the Host fake
# (tests/host-fake.sh) under a GitHub origin and an Azure DevOps origin.
# `push` says whether the audit can push to the PR's head branch: only a head
# on origin itself, so a fork's head is report-only, `push_detail` saying why.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
real_git=$(command -v git)
g() { "$real_git" -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
export GIT_ALLOW_PROTOCOL=file
mkdir -p "$work/bin"
{
  g init -q --bare "$work/origin.git"
  g clone -q "$work/origin.git" "$work/repo"
  cd "$work/repo"
  g commit -q --allow-empty -m init && g push -q origin main
  g push -q origin main:contrib/thing
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }
head=$(git -C "$work/repo" rev-parse HEAD)
cd - >/dev/null || exit 2

admitted() {
  rm -rf "$SHIP_FAKE"; mkdir -p "$SHIP_FAKE"
  printf 'me\n'   > "$SHIP_FAKE/host_identity.1.json"
  printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"
  jq -n --arg h "$head" '{number: 12, state: "open", head_ref: "contrib/thing", head_sha: $h, base_ref: "main", fork: null}' \
    > "$SHIP_FAKE/host_pr_get.1.json"
}
preflight() { ( cd "$work/repo" && PATH="$work/bin:$PATH" bash "$scripts/preflight.sh" "$@" 2>/dev/null ); }
# Reasons an audit decides: the profile and composes reasons a bare fixture
# repo raises are not this test's subject.
au() { jq -c '[.reasons[] | select(test("^(not auditable|already claimed|existing PR|existing branch|worktree exists|issue #)"))]' <<<"$1"; }

out=$(preflight none --audit 12); rc=$?
check_rc "a task spec with --audit is refused" 2 "$rc"
check "naming why" "audit refused: an audit run takes a PR, not a task spec" "$(jq -r .error <<<"$out")"
out=$(preflight 5 --audit 12); rc=$?
check_rc "an issue with --audit is refused" 2 "$rc"
check "naming why" "audit refused: an audit run takes a PR, not an issue" "$(jq -r .error <<<"$out")"
out=$(preflight --audit 12 --unattended); rc=$?
check_rc "--unattended with --audit is refused" 2 "$rc"
check "naming why" "audit refused: an audit run is attended only" "$(jq -r .error <<<"$out")"
out=$(preflight --audit 12 --rework); rc=$?
check_rc "--rework with --audit is refused" 2 "$rc"
out=$(preflight --audit x); rc=$?
check_rc "a PR that is no number is a usage error" 2 "$rc"

for origin in https://github.com/owner/repo.git https://dev.azure.com/org/proj/_git/repo; do
  git_shim "$work/bin/git" "$real_git" "$origin"
  h=${origin#https://}; h=${h%%/*}

  admitted
  out=$(preflight --audit 12)
  check "$h: admitted" '[]' "$(au "$out")"
  check "$h: audit names the PR, its slug, branch, head and base" \
    "$(jq -nc --arg h "$head" '{pr: 12, slug: "audit-pr-12", branch: "contrib/thing", head_sha: $h, base_ref: "main", push: true, push_detail: null}')" \
    "$(jq -c .audit <<<"$out")"
  check "$h: no issue is read" 0 "$(grep -c '^host_issue' "$SHIP_FAKE/calls")"
  check "$h: a plain run answers audit null" null "$(jq -c .audit <<<"$(preflight none)")"
  # 012 would key the Run file audit-pr-12 while the PR reads as 012 elsewhere.
  out=$(preflight --audit 012); rc=$?
  check_rc "$h: a PR number with a leading zero is a usage error" "2 usage" "$rc $(jq -r '.error | split(":")[0]' <<<"$out")"
  out=$(preflight --audit 12 --audit 13); rc=$?
  check_rc "$h: a second --audit is a usage error" "2 usage" "$rc $(jq -r '.error | split(":")[0]' <<<"$out")"

  admitted
  jq '.state = "merged"' "$SHIP_FAKE/host_pr_get.1.json" > "$work/p" && mv "$work/p" "$SHIP_FAKE/host_pr_get.1.json"
  out=$(preflight --audit 12); rc=$?
  check_rc "$h: a PR not open is not actionable" 1 "$rc"
  check "$h: and names its state" '["not auditable: PR #12 is merged"]' "$(au "$out")"
  check "$h: and admits nothing" null "$(jq -c .audit <<<"$out")"

  admitted
  touch "$SHIP_FAKE/host_pr_get.1.fail"
  check "$h: an unreadable PR" '["not auditable: PR #12 unreadable"]' "$(au "$(preflight --audit 12)")"

  admitted
  printf 'not json\n' > "$SHIP_FAKE/host_pr_get.1.json"
  check "$h: an unparseable PR is unreadable" '["not auditable: PR #12 unreadable"]' "$(au "$(preflight --audit 12)")"

  for edits in false true null; do
    admitted
    jq --argjson e "$edits" '.fork = {repo: "them/repo", maintainer_edits: $e}' "$SHIP_FAKE/host_pr_get.1.json" > "$work/p" && mv "$work/p" "$SHIP_FAKE/host_pr_get.1.json"
    out=$(preflight --audit 12)
    case $edits in
      false) why="head on fork them/repo with maintainer edits off" ;;
      true) why="head on fork them/repo: ship pushes only to origin's branches" ;;
      null) why="head on fork them/repo" ;;
    esac
    check "$h: a fork's head (maintainer edits $edits) is admitted" '[]' "$(au "$out")"
    check "$h: and is report-only, saying why" "false $why" "$(jq -r '"\(.audit.push) \(.audit.push_detail)"' <<<"$out")"
  done

  admitted
  jq 'del(.fork)' "$SHIP_FAKE/host_pr_get.1.json" > "$work/p" && mv "$work/p" "$SHIP_FAKE/host_pr_get.1.json"
  check "$h: a PR read with no fork field is unreadable" '["not auditable: PR #12 unreadable"]' "$(au "$(preflight --audit 12)")"

  for k in state head_ref head_sha base_ref; do
    for edit in 'del(.[$k])' '.[$k] = ""'; do
      admitted
      jq --arg k "$k" "$edit" "$SHIP_FAKE/host_pr_get.1.json" > "$work/p" && mv "$work/p" "$SHIP_FAKE/host_pr_get.1.json"
      check "$h: a PR read with $edit for $k is unreadable" '["not auditable: PR #12 unreadable"]' "$(au "$(preflight --audit 12)")"
    done
  done
done

finish
