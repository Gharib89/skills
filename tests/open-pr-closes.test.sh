#!/usr/bin/env bash
# `open-pr <parent> --closes <sub-issue>`, a split run's form (#1734): the PR
# closes the sub-issue and leaves the run's own issue, the parent, open, while
# the branch suffix still names the parent. Driven over the Host fake with each
# adapter's own create-body and create-command functions put back over it, so
# the closing link is the one that host would get, in a throwaway repo whose
# pushes land in a local bare repo.
# Turn check: names open-pr.sh, body.sh and core.sh, whose fixture lives in tests/open-pr-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

root=$PWD; branch=fix/thing-74
source tests/open-pr-lib.sh
# The fake answers every read; the two create functions are the adapter's own.
cat > "$work/adapter.sh" <<FAKE
R=repos/owner/repo
source "$root/skills/ship-run/scripts/host/\$SHIP_HOST.d/prs.sh"
_real=\$(declare -f host_pr_create_body host_pr_create_cmd)
source "$root/tests/host-fake.sh" || return 1
eval "\$_real"
FAKE
export SHIP_HOST_ADAPTER=$work/adapter.sh
hosted() { [ -s "$SHIP_FAKE/calls" ] && echo called || echo none; }
run()    { ( cd "$repo" && bash "$open" "$@" 2>/dev/null ); }
pre()    { run "$1" --title "fix: a thing" --body-file "$work/body.md" "${@:2}"; }
body()   { printf '%s\n' "$1" > "$work/body.md"; }
closes() { bash -c 'source "$1"; ship_body_closes "$2" "$3" && echo yes || echo no' _ "$root/skills/ship-run/scripts/_lib.sh" "$1" "$2"; }

# --- the create ------------------------------------------------------------
reset; fx host_pr_for_branch null
body $'Part of #74\n\n## Summary\n\nx'
out=$(pre 74 --closes 866); rc=$?
check_rc "a split run's pre-create call exits 0" 0 "$rc"
check "it pushes the parent's branch" pushed "$(pushed)"
made=$(cat "$(jq -r .body_file <<<"$out")")
check "the prepared body closes the sub-issue and not the parent" "yes no" "$(closes "$made" 866) $(closes "$made" 74)"
check "the payload the create posts closes the sub-issue and not the parent" "yes no" \
  "$(p=$(jq -r .body "$work/body.create.json"); echo "$(closes "$p" 866) $(closes "$p" 74)")"

# The parent named without a claim: a reference, a code span, a longer number.
for ok in 'Part of #74' 'the old body said `Closes #74`' 'Closes #740'; do
  reset; fx host_pr_for_branch null
  body "$(printf 'Closes #866\n\n## Summary\n\n%s' "$ok")"
  pre 74 --closes 866 >/dev/null; rc=$?
  check_rc "a body holding '$ok' is not refused" 0 "$rc"
done

forms=('Closes: #74' 'Closes owner/repo#74' 'Closes: https://github.com/owner/repo/issues/74' 'Closes GH-74')
for bad in 'Closes #74' 'the merge would have closed #74' 'Closes #866, #74' "${forms[@]}"; do
  reset; fx host_pr_for_branch null
  body "$(printf 'Closes #866\n\n## Summary\n\n%s' "$bad")"
  out=$(pre 74 --closes 866); rc=$?
  check_rc "a body holding '$bad' is refused" 1 "$rc"
  check "'$bad': the refusal names the parent and says to reword" yes \
    "$(e=$(jq -r .error <<<"$out"); [[ $e == *'closes #74,'*'reword'* ]] && echo yes || echo "$e")"
  check "'$bad': nothing is pushed" none "$(pushed)"
done

body $'Closes #866\n\n## Summary'
for bad in 'Closes #74' 'quote `Closes #74`' "${forms[@]}"; do
  reset; fx host_pr_for_branch null
  out=$(run 74 --title "fix: $bad" --body-file "$work/body.md" --closes 866); rc=$?
  check_rc "a title holding '$bad' is refused" 1 "$rc"
  check "'$bad': the refusal names the title and the parent" "title closes #74, the run's own issue, which stays open under --closes 866: reword it (backticks do not shield a keyword there)" \
    "$(jq -r .error <<<"$out")"
  check "'$bad' in the title: nothing is pushed" none "$(pushed)"
done
reset; fx host_pr_for_branch null
run 74 --title "fix: part of #74, closes other/repo#74" --body-file "$work/body.md" --closes 866 >/dev/null; rc=$?
check_rc "a title that only mentions the parent is not refused" 0 "$rc"
reset; fx host_pr_for_branch null
body $'Closes: #74\n\n## Summary'
out=$(run 74 --title "fix: closes #74" --body-file "$work/body.md"); rc=$?
check_rc "without --closes a title that closes the issue is not refused" 0 "$rc"
check "a body closing it with a colon gets no second closing line" $'Closes: #74\n\n## Summary' "$(cat "$(jq -r .body_file <<<"$out")")"

body $'Closes #866\n\n## Summary'
reset; fx host_pr_for_branch null
out=$(pre 866); rc=$?
check_rc "the sub-issue as the run's issue is still refused on the parent's branch" 2 "$rc"
check "for the branch suffix" "branch fix/thing-74 does not end in -866; is this the run's worktree?" "$(jq -r .error <<<"$out")"
check "and nothing is pushed" none "$(pushed)"

# --- Azure DevOps: the work item is the link -------------------------------
reset; fx host_pr_for_branch null
git -C "$repo" remote set-url origin https://dev.azure.com/org/proj/_git/repo
body $'Part of #74\n\n## Summary'
out=$(pre 74 --closes 866); rc=$?
check_rc "a split run's pre-create call on Azure DevOps exits 0" 0 "$rc"
check "the create links the sub-issue's work item alone" "--work-items 866" \
  "$(jq -r .create <<<"$out" | grep -o -- '--work-items.*')"
git -C "$repo" remote set-url origin https://github.com/owner/repo.git

# --- the verify ------------------------------------------------------------
open_pr() { # <body> [<title>]
  reset
  fx host_pr_for_branch '{"number": 12, "state": "open", "head_sha": "x"}'
  jq -n --arg body "$1" --arg t "${2:-t}" '{number: 12, url: "https://example.invalid/pull/12", title: $t, body: $body,
    head_sha: "x", head_ref: "fix/thing-74", base_ref: "main", draft: false, state: "open",
    mergeable: "clean", created_at: "2026-11-15T10:00:00Z"}' > "$SHIP_FAKE/host_pr_get.1.json"
}
open_pr $'Closes #866\nPart of #74\n\n## Summary'
out=$(run 74 --verify --closes 866); rc=$?
check_rc "verify on a body closing the sub-issue alone exits 0" 0 "$rc"
check "it answers with the PR" 12 "$(jq -r .number <<<"$out")"

open_pr $'Closes #866\n\n## Summary\n\nwould have closed #74'
out=$(run 74 --verify --closes 866); rc=$?
check_rc "verify on a body closing both exits 1" 1 "$rc"
check "and names the parent alone" "PR #12 body closes #74, the run's own issue, which stays open" "$(jq -r .error <<<"$out")"

open_pr $'Part of #74\n\n## Summary'
out=$(run 74 --verify --closes 866); rc=$?
check_rc "verify on a body lacking the sub-issue's link exits 1" 1 "$rc"
check "and names the sub-issue alone" 'PR #12 body does not close #866' "$(jq -r .error <<<"$out")"

open_pr $'Closes #74\n\n## Summary'
out=$(run 74 --verify --closes 866); rc=$?
check_rc "verify on a body closing the parent instead exits 1" 1 "$rc"
check "and names both failures" "PR #12 body does not close #866 and closes #74, the run's own issue, which stays open" \
  "$(jq -r .error <<<"$out")"

for bad in "${forms[@]}"; do
  open_pr $'Closes #866\n\n## Summary\n\n'"$bad"
  out=$(run 74 --verify --closes 866); rc=$?
  check_rc "verify on a body holding '$bad' exits 1" 1 "$rc"
  check "'$bad': it names the parent" "PR #12 body closes #74, the run's own issue, which stays open" "$(jq -r .error <<<"$out")"
  open_pr $'Closes #866\n\n## Summary' "fix: $bad"
  out=$(run 74 --verify --closes 866); rc=$?
  check_rc "verify on a title holding '$bad' exits 1" 1 "$rc"
  check "'$bad': it names the title and its fix" "PR #12 title closes #74, the run's own issue, which stays open: reword it with update-pr-title (backticks do not shield a keyword there)" "$(jq -r .error <<<"$out")"
done
open_pr $'Closes: #74\n\n## Summary' 'fix: closes #74'
run 74 --verify >/dev/null; rc=$?
check_rc "verify without --closes passes a colon form, whatever the title" 0 "$rc"

# --- usage errors, before any host call --------------------------------------
takes="--closes takes the number of the sub-issue"
usage_case() { # <label> <error prefix> <args...>
  local label=$1 want=$2 rc out; shift 2
  reset; out=$(run "$@"); rc=$?
  check_rc "$label is a usage error" 2 "$rc"
  check "$label answers the expected error" yes "$(e=$(jq -r .error <<<"$out"); [[ $e == "$want"* ]] && echo yes || echo "$e")"
  check "$label makes no host call" none "$(hosted)"
  check "$label pushes nothing" none "$(pushed)"
}
body $'Closes #866\n\n## Summary'
c=(--title "fix: a thing" --body-file "$work/body.md")
usage_case "--closes on a none run" "$takes" none "${c[@]}" --closes 866
usage_case "--closes with the run's own issue" "$takes" 74 "${c[@]}" --closes 74
usage_case "--closes with the run's own issue zero-padded" "$takes" 74 "${c[@]}" --closes 074
usage_case "--closes with a word" "$takes" 74 "${c[@]}" --closes sub
usage_case "--closes with no value" "usage: " 74 "${c[@]}" --closes
usage_case "--closes under --verify with the run's own issue" "$takes" 74 --verify --closes 74
usage_case "--closes under --rework" "usage: " 74 --rework --closes 866
usage_case "--closes before --rework" "usage: " 74 --closes 866 --rework

finish
