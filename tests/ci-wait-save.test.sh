#!/usr/bin/env bash
# #1483: `ci-wait --save <issue|slug>` writes its settled answer as `ci-wait.json`
# beside the run's Run file, the file `run-file gate summary` reads, so no run
# saves it by hand. A `pending` answer is no settled answer and is not saved; its
# cursor carries the save, so the resumed call saves without the flag. A save
# with no Run file to sit beside is refused before any host read. Over the Host
# fake, in a throwaway checkout with its record root under a temp state home.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/ci-wait.sh
runfile=$PWD/skills/ship-run/scripts/run-file.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh XDG_STATE_HOME=$work/state
mkdir -p "$SHIP_FAKE"
repo=$work/repo
mkdir -p "$repo/docs/agents"
printf '# Ship profile\n\nSchema: 3\n\n## CI\n\nLegs:\ntest: npm test\nNo-checks legal: no\nPush policy: Default.\n\n## Reviewers\n' \
  > "$repo/docs/agents/ship.md"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git

ans() { printf '%s\n' "$2" > "$SHIP_FAKE/host_pr_checks.$1.json"; }
rows() { printf '%s\n' "$@" | jq -sc .; }
row() { jq -cn --arg n "$1" --arg s "$2" '{name: $n, status: $s}'; }
reset() { rm -f "$SHIP_FAKE"/*; }
ci() { ( cd "$repo" && SHIP_CI_WAIT_GRACE=1 bash "$mech" 7 --interval 1 "$@" 2>/dev/null ); }

# --- a save with no Run file -------------------------------------------------------

reset; ans 1 "$(rows "$(row test success)")"
out=$(ci --timeout 5 --save 5); rc=$?
check_rc "a save with no Run file: exits 2" 2 "$rc"
check "and names run-file init" yes "$(case $(jq -r .error <<<"$out") in *'run-file init'*) echo yes ;; *) echo no ;; esac)"
check "it reads no host" 0 "$(grep -c . "$SHIP_FAKE/calls" 2>/dev/null || echo 0)"
out=$(ci --timeout 5 --save ../5); rc=$?
check_rc "a save id that walks out of the record root: exits 2" 2 "$rc"

# --- a settled answer is saved where gate summary reads it -------------------------

rf=$(cd "$repo" && bash "$runfile" init 5 | jq -r .run_file)
saved=$(dirname "$rf")/ci-wait.json
reset; ans 1 "$(rows "$(row test success)")"
out=$(ci --timeout 5 --save 5); rc=$?
check_rc "green with --save exits as without it" 0 "$rc"
check "the saved file is the answer printed" "$out" "$(cat "$saved" 2>/dev/null)"
check "stamped with when it settled, for run-file timing" true \
  "$(jq '(now - (.settled_at | fromdateiso8601)) as $age | $age >= 0 and $age < 60' "$saved")"

reset; ans 1 "$(rows "$(row test failure)")"
out=$(ci --timeout 5 --save 5); rc=$?
check_rc "a red leg with --save exits 1" 1 "$rc"
check "a red answer is settled too, and replaces the green one" checks-failed "$(jq -r .status "$saved")"

# --- a --scratchpad root, as run-file init took it ---------------------------------

pad=$work/pad
padrf=$(cd "$repo" && bash "$runfile" init 6 --scratchpad "$pad" | jq -r .run_file)
reset; ans 1 "$(rows "$(row test success)")"
out=$(ci --timeout 5 --save 6 --scratchpad "$pad"); rc=$?
check_rc "a save under a --scratchpad root exits 0" 0 "$rc"
check "and lands beside that root's Run file" "$out" "$(cat "$(dirname "$padrf")/ci-wait.json" 2>/dev/null)"
out=$(ci --timeout 5 --scratchpad "$pad"); rc=$?
check_rc "--scratchpad with no --save: exits 2" 2 "$rc"

# --- pending is not saved; its cursor carries the save ------------------------------

reset; rm -f "$saved"; ans 1 "$(rows "$(row test pending)")"; ans 2 "$(rows "$(row test success)")"
out=$( cd "$repo" && SHIP_CALL_CAP=1 SHIP_CI_WAIT_GRACE=1 bash "$mech" 7 --interval 5 --timeout 30 --save 5 2>/dev/null ); rc=$?
check "a call past its cap answers pending" pending "$(jq -r .status <<<"$out")"
check "and has not settled" false "$(jq 'has("settled_at")' <<<"$out")"
check "and saves nothing" no "$([ -f "$saved" ] && echo yes || echo no)"
cursor=$(jq -r .cursor <<<"$out")
out=$(ci --cursor "$cursor"); rc=$?
check_rc "the resumed call settles green" 0 "$rc"
check "and saves it with no --save of its own" "$out" "$(cat "$saved" 2>/dev/null)"

finish
