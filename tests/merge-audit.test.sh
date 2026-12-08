#!/usr/bin/env bash
# An Audit run (ADR 0025) keeps its own Run file, keyed by the `audit-pr-<pr>`
# slug: `run-file init` writes it fresh, so no reviewer round the contributor's
# run spent counts against it, the owner's "merge" is a `human` admission at the
# reviewed head, and `merge <pr> none <head> --run audit-pr-<pr>` reads that
# record, merges the head and reads the PR back merged. A slug with no admission
# merges nothing. Driven over tests/merge-lib.sh's origin and Host fake.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/merge-lib.sh

printf '%s\n' '## Reviewers' '' '### claude' '' '### codex' > "$work/profile.md"
out=$(cd "$repo" && bash "$runfm" init audit-pr-7 --from-profile "$work/profile.md" 2>/dev/null); rc=$?
check_rc "init writes the audit's own Run file" 0 "$rc"
check "under the audit's slug" "$rr/ship-audit-pr-7/run.md" "$(jq -r .run_file <<<"$out")"
check "its reviewers phase names each reviewer" true \
  "$(grep -q '^- \[ \] 7 · Reviewers: claude, codex' "$rr/ship-audit-pr-7/run.md" && echo true)"
check "with no round spent: a fresh cap per reviewer" 0 "$(grep -c '^Round:' "$rr/ship-audit-pr-7/run.md")"

( cd "$repo" && bash "$runfm" gate admit human --head "$A" --issue audit-pr-7 >/dev/null 2>&1 ); rc=$?
check_rc "the owner's merge admits" 0 "$rc"
adm=$(grep -E "^- [0-9]{2}:[0-9]{2} $A human\$" "$rr/ship-audit-pr-7/run.md")
check "as a human admission at the reviewed head" 1 "$(grep -c . <<<"$adm")"

reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
out=$(runas audit-pr-8 7 none "$A" 2>/dev/null); rc=$?
check_rc "a slug with no admission merges nothing" 1 "$rc"
err=$(jq -r .error <<<"$out")
check "naming the missing record" no-gate-record "${err%%:*}"
no_merge "no admission"

reset; push_at "$A"; pr 1 open "$A"; pr 2 merged "$A"
out=$(runas audit-pr-7 7 none "$A" 2>/dev/null); rc=$?
check_rc "merge none with the audit's slug merges the admitted head" 0 "$rc"
check "the reviewed head reaches the host's merge call" "host_pr_merge${T}7${T}fix: x (#7)${T}$A" \
  "$(grep '^host_pr_merge' "$SHIP_FAKE/calls")"
check "and the PR is read back merged after the call" true \
  "$(awk '/^host_pr_merge/ { m = 1 } m && /^host_pr_get/ { r = 1 } END { print (r ? "true" : "false") }' "$SHIP_FAKE/calls")"
check "merged answers true" true "$(jq -r .merged <<<"$out")"

# A report-only audit (#1604) of a fork's PR from the contributor's own `main`:
# the head branch shares the base's name, which is no refusal for a fork; the
# merge deletes nothing on origin and keeps the merged head for cleanup under the
# report-only audit's branch name, audit-pr-7, whatever the checkout holds, and
# not under the fork's branch name.
g worktree add -q -b elsewhere "$work/audit" "$A"
reset; push_at "$A"
for n in 1 2; do
  jq -n --arg h "$A" --arg s "$([ $n = 1 ] && echo open || echo merged)" '{number: 7, title: "fix: x", head_sha: $h,
    head_ref: "main", base_ref: "main", state: $s, fork: {repo: "them/repo", maintainer_edits: false}}' > "$SHIP_FAKE/host_pr_get.$n.json"
done
out=$( (cd "$work/audit" && bash "$mech" 7 none "$A" --run audit-pr-7 --worktree "$work/audit") 2>/dev/null); rc=$?
check_rc "a fork's PR from its own main merges" 0 "$rc"
check "the remote branch reads deleted, nothing on origin being the fork's" true "$(jq -r .remote_branch_deleted <<<"$out")"
check "origin's main is not deleted" true "$(git -C "$origin" rev-parse -q --verify refs/heads/main >/dev/null && echo true)"
check "origin's same-named branch is left" "$A" "$(at)"
check "the merged head is kept under audit-pr-7, not the checkout's branch" "$A" "$(g rev-parse -q --verify refs/ship/merged/audit-pr-7)"
check "and not under the fork's branch name" "" "$(g rev-parse -q --verify refs/ship/merged/main)"
check "nor under the checkout's branch" "" "$(g rev-parse -q --verify refs/ship/merged/elsewhere)"
g worktree remove --force "$work/audit"; g branch -q -D elsewhere

# The base moves mid-audit, after the owner's word on A (#1601): the merge is
# refused stale-base, and the audit's fresh base merge, admitted at its own
# head, merges.
git -C "$work/seed" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "a sibling PR merges"
git -C "$work/seed" push -q "$origin" main
reset; push_at "$A"; pr 1 open "$A"
out=$(runas audit-pr-7 7 none "$A" 2>/dev/null); rc=$?
check_rc "a base that moved after the audit's admission is refused" 1 "$rc"
check "as stale-base" "stale-base: behind 1 on origin/main" "$(jq -r .error <<<"$out")"
no_merge "a base that moved mid-audit"
g fetch -q origin; g switch -q --detach "$A"; g merge -q --no-edit origin/main; M=$(g rev-parse HEAD)
admit audit-pr-7 "$M"
reset; push_at "$M"; pr 1 open "$M"; pr 2 merged "$M"
out=$(runas audit-pr-7 7 none "$M" 2>/dev/null); rc=$?
check_rc "the fresh base merge, admitted at its head, merges" 0 "$rc"
check "the merged head is the fresh merge" "host_pr_merge${T}7${T}fix: x (#7)${T}$M" \
  "$(grep '^host_pr_merge' "$SHIP_FAKE/calls")"

finish
