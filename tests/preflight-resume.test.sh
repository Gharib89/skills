#!/usr/bin/env bash
# `preflight <n> --resume` re-admits the caller's own in-flight run, so a
# resumed session re-enters through `/ship-run <n> --resume` and reloads the
# skill and its frontmatter hooks (#1536). It admits only when the claim is the
# signed-in identity's alone, the issue's Run file exists, and exactly one
# worktree is on a `<type>/<slug>-<n>` branch; every other shape is one `not
# resumable: <detail>` reason. A plain `preflight <n>` refuses the same state as before.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
real_git=$(command -v git)
g() { "$real_git" -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
export GIT_ALLOW_PROTOCOL=file XDG_STATE_HOME=$work/state
mkdir -p "$work/bin"
{
  g init -q --bare "$work/origin.git"
  g clone -q "$work/origin.git" "$work/repo"
  cd "$work/repo"
  g commit -q --allow-empty -m init && g push -q origin main
  g push -q origin main:feat/y-5
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }
cd - >/dev/null || exit 2
# git on PATH answers origin's URL as GitHub's; $1, a shell line, runs first.
shim() {
  printf '#!/usr/bin/env bash\n%s\n%s\nexec "%s" "$@"\n' \
    '[ "$*" = "remote get-url origin" ] && { echo https://github.com/owner/repo.git; exit 0; }' \
    "${1:-}" "$real_git" > "$work/bin/git"
  chmod +x "$work/bin/git"
}
shim

wt=$work/repo/.claude/worktrees/y-5
# The in-flight run: claimed by `me`, its Run file written, its worktree on
# feat/y-5, no PR open yet.
in_flight() {
  rm -rf "$SHIP_FAKE" "$XDG_STATE_HOME"; mkdir -p "$SHIP_FAKE"
  printf 'me\n'   > "$SHIP_FAKE/host_identity.1.json"
  printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"
  jq -n '{number: 5, state: "open", is_pr: false, labels: ["ready-for-agent"], assignees: ["me"]}' \
    > "$SHIP_FAKE/host_issue_get.1.json"
  jq -n '{closing: [], mentions: []}' > "$SHIP_FAKE/host_issue_linked_prs.1.json"
  ( cd "$work/repo" && bash "$scripts/run-file.sh" init 5 --tripwires None. >/dev/null 2>&1 )
  [ -d "$wt" ] || "$real_git" -C "$work/repo" worktree add -q "$wt" feat/y-5 >/dev/null 2>&1 \
    || "$real_git" -C "$work/repo" worktree add -q -b feat/y-5 "$wt" origin/feat/y-5 >/dev/null 2>&1
}
run_file=$(cd "$work/repo" && bash "$scripts/run-file.sh" init 5 --tripwires None. 2>/dev/null | jq -r .run_file)
preflight() { ( cd "$work/repo" && PATH="$work/bin:$PATH" bash "$scripts/preflight.sh" "$@" 2>/dev/null ); }
# Reasons a resume decides: the profile and composes reasons a bare fixture
# repo raises are not this test's subject.
rs() { jq -c '[.reasons[] | select(test("^(not resumable|already claimed|existing PR|existing branch|worktree exists)"))]' <<<"$1"; }
set_issue() { jq "$1" "$SHIP_FAKE/host_issue_get.1.json" > "$work/i" && mv "$work/i" "$SHIP_FAKE/host_issue_get.1.json"; }

in_flight
out=$(preflight 5 --resume)
check "admitted" '[]' "$(rs "$out")"
check "resume names the Run file, worktree and branch, and no PR" \
  "$(jq -nc --arg r "$run_file" --arg w "$wt" '{run_file: $r, worktree: $w, branch: "feat/y-5", pr: null}')" \
  "$(jq -c .resume <<<"$out")"
check "a plain run's preflight carries no resume" 'null' "$(preflight 5 | jq -c .resume)"

in_flight
jq -n '{closing: [{number: 9, state: "open"}], mentions: []}' > "$SHIP_FAKE/host_issue_linked_prs.1.json"
out=$(preflight 5 --resume)
check "an open closing PR is the run's own, not a reason" '[]' "$(rs "$out")"
check "resume names the open PR" '9' "$(jq -c .resume.pr <<<"$out")"

in_flight
touch "$wt/uncommitted"
check "the run's uncommitted work does not refuse it" '[]' "$(rs "$(preflight 5 --resume)")"
rm "$wt/uncommitted"

in_flight
rm -f "$run_file"
out=$(preflight 5 --resume)
check "no Run file" '["not resumable: no Run file"]' "$(rs "$out")"
check "a refused resume names nothing" 'false null' "$(jq -r '"\(.ok) \(.resume)"' <<<"$out")"

in_flight; set_issue '.assignees = []'
check "not claimed" '["not resumable: not claimed"]' "$(rs "$(preflight 5 --resume)")"
in_flight; set_issue '.assignees = ["other"]'
check "claimed by another identity" '["not resumable: claimed by other"]' "$(rs "$(preflight 5 --resume)")"
in_flight; set_issue '.assignees = ["me", "other"]'
check "a shared claim" '["not resumable: claimed by me, other"]' "$(rs "$(preflight 5 --resume)")"

in_flight
"$real_git" -C "$work/repo" worktree remove --force "$wt"
check "no worktree on the branch" '["not resumable: no worktree on a <type>/<slug>-5 branch"]' "$(rs "$(preflight 5 --resume)")"

# A worktree a host made outside ship's container (a T3 or IDE worktree the run
# adopted) is the run's worktree too.
in_flight
"$real_git" -C "$work/repo" worktree remove --force "$wt"
"$real_git" -C "$work/repo" worktree add -q "$work/elsewhere-5" feat/y-5 >/dev/null 2>&1
out=$(preflight 5 --resume)
check "an adopted worktree outside the container is admitted" '[]' "$(rs "$out")"
check "resume names the adopted worktree" "$work/elsewhere-5" "$(jq -r .resume.worktree <<<"$out")"
"$real_git" -C "$work/repo" worktree add -q -b feat/z-5 "$wt" origin/main >/dev/null 2>&1
check "two worktrees on <type>/<slug>-5 branches" "[\"not resumable: several worktrees on a <type>/<slug>-5 branch: $work/elsewhere-5, $wt\"]" \
  "$(rs "$(preflight 5 --resume)")"
"$real_git" -C "$work/repo" worktree remove --force "$wt"
"$real_git" -C "$work/repo" branch -q -D feat/z-5
"$real_git" -C "$work/repo" worktree remove --force "$work/elsewhere-5"

# Only isolate's branch shape counts, and never the main checkout: a `-15`
# branch, an unprefixed `x-5` and the main checkout on a `-5` branch are not the
# run's worktree.
in_flight
"$real_git" -C "$work/repo" worktree add -q -b feat/y-15 "$work/d15" origin/main >/dev/null 2>&1
"$real_git" -C "$work/repo" worktree add -q -b x-5 "$work/dx5" origin/main >/dev/null 2>&1
"$real_git" -C "$work/repo" checkout -q -b feat/m-5 >/dev/null 2>&1
out=$(preflight 5 --resume)
check "decoy branches and the main checkout are not the run's worktree" '[]' "$(rs "$out")"
check "the run's own worktree is still the one named" "$wt" "$(jq -r .resume.worktree <<<"$out")"
"$real_git" -C "$work/repo" checkout -q main
"$real_git" -C "$work/repo" worktree remove --force "$work/d15"
"$real_git" -C "$work/repo" worktree remove --force "$work/dx5"

# A record root that cannot be named is unreadable, not "no Run file".
in_flight
printf '#!/bin/sh\nexit 1\n' > "$work/bin/cksum"; chmod +x "$work/bin/cksum"
check "Run file unreadable" '["not resumable: Run file unreadable"]' "$(rs "$(preflight 5 --resume)")"
rm "$work/bin/cksum"

# A worktree list git cannot give is unreadable, not "no worktree".
in_flight
shim '[ "$3 $4" = "worktree list" ] && exit 128'
check "worktrees unreadable" '["not resumable: worktrees unreadable"]' "$(rs "$(preflight 5 --resume)")"
shim

# The plain run's stops are unchanged for the same in-flight state.
in_flight
check "a plain run still stops on the claim, the branch and the worktree" \
  "[\"already claimed: me\",\"existing branch: feat/y-5\",\"worktree exists: $wt\"]" "$(rs "$(preflight 5)")"

# --resume is attended, issue-only, and not a rework.
usage_line='usage: preflight <issue|none> [--unattended] | preflight <issue> --rework [--feedback] | preflight <issue> --resume | preflight canary'
check_rc "--resume --unattended is a usage error" 2 "$(preflight 5 --resume --unattended >/dev/null; echo $?)"
check "--resume --unattended names the usage line" "$usage_line" "$(preflight 5 --resume --unattended | jq -r .error)"
check_rc "--resume on a free-text run is a usage error" 2 "$(preflight none --resume >/dev/null; echo $?)"
check_rc "--resume with --rework is a usage error" 2 "$(preflight 5 --resume --rework >/dev/null; echo $?)"
check_rc "--resume with --feedback is a usage error" 2 "$(preflight 5 --resume --feedback >/dev/null; echo $?)"

finish
