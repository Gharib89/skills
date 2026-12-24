#!/usr/bin/env bash
# Shared by tests/merge*.test.sh: a local bare origin whose path names GitHub,
# the Host fake, a feature branch with two heads A and C, run `t` admitted at
# both, and the helpers each case uses. Sourced from the repo root, never run.
# shellcheck disable=SC2034 # the sourcing test reads these
source tests/lib.sh
T=$'\t'  # the calls log separates arguments with a tab

mech=$PWD/skills/ship-run/scripts/merge.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
origin=$work/github.com/owner/repo.git; repo=$work/repo; export SHIP_FAKE=$work/fake
export SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh SHIP_MERGE_CHECKS_GRACE=0
mkdir -p "$SHIP_FAKE"
git init -q --bare -b main "$origin"
git init -q -b main "$work/seed"
git -C "$work/seed" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
git -C "$work/seed" push -q "$origin" main
# A PR may target `release`: merge fetches its base, so that branch exists on origin, level with main.
git -C "$work/seed" push -q "$origin" main:release
git clone -q "$origin" "$repo"
g() { git -C "$repo" -c user.name=t -c user.email=t@t "$@"; }
# sd: git in the clone other PRs land from, which moves a base on origin.
sd() { git -C "$work/seed" -c user.name=t -c user.email=t@t "$@"; }
g switch -q -c fix/x
g commit -q --allow-empty -m "the gated head"; A=$(g rev-parse HEAD)
g commit -q --allow-empty -m "a later commit"; C=$(g rev-parse HEAD)

export XDG_STATE_HOME=$work/state
rr=$(cd "$repo" && bash -c 'source "$1"; ship_record_root' _ "$(dirname "$mech")/_lib.sh") || exit 2
runfm=$PWD/skills/ship-run/scripts/run-file.sh
# admit <slug> <head> [clean]: the record `merge` reads, written by the mechanic that owns it.
admit() { mkdir -p "$rr/ship-$1"; : >> "$rr/ship-$1/run.md"; ( cd "$repo" && bash "$runfm" gate admit human --head "$2" --issue "$1" >/dev/null 2>&1 ); }
admit t "$A"; admit t "$C"

# Every case below merges as run `t`, which holds a record for both heads.
run()    { ( cd "$repo" && bash "$mech" "$@" --run t ); }
runas()  { local s=$1; shift; ( cd "$repo" && bash "$mech" "$@" --run "$s" ); }
profile() { mkdir -p "$repo/docs/agents"; printf '%s\n' "$1" > "$repo/docs/agents/ship.md"; }
no_profile() { rm -rf "$repo/docs"; }
merge_calls() { cat "$SHIP_FAKE/calls" 2>/dev/null | grep -c '^host_pr_merge'; }
no_merge() { check "$1: no merge call reaches the host" 0 "$(merge_calls)"; check "$1: the branch stays on origin" "$A" "$(at)"; }
reset()  { rm -rf "$SHIP_FAKE"; mkdir -p "$SHIP_FAKE"; }
pr()     { jq -n --arg s "$2" --arg h "$3" --arg b "${4:-main}" '{number: 7, title: "fix: x", head_sha: $h,
             head_ref: "fix/x", base_ref: $b, state: $s}' > "$SHIP_FAKE/host_pr_get.$1.json"; }
at()     { git -C "$origin" rev-parse -q --verify refs/heads/fix/x; }
push_at() { g push -q -f origin "$1:refs/heads/fix/x"; }

# The clean gate grades the profile committed at the head against the base, so
# both carry it: main gets the profile, and the head H merges main in.
setup_profile() { # setup_profile <Merge: value> [<another ## PR line>]
  profile "$(printf '## CI\n\nLegs:\n  build: the build\nNo-checks legal: no\n\n## Reviewers\n\nNone.\n\n## PR\n\nMerge: %s\n%s' "$1" "${2:-}")"
  g switch -q main && g add docs/agents/ship.md && g commit -q -m "profile $1" && g push -q origin main \
    && g remote set-head origin main && g switch -q fix/x && g merge -q --no-edit main && H=$(g rev-parse HEAD)
}
# A Run file the clean gate reads as clean at H, admitted clean when the gate
# says so.
clean_run() { # clean_run <slug>
  mkdir -p "$rr/ship-$1"
  printf '%s\n' '# ship run' "- [x] 4 · Docs-sync + self-review (10:00→10:05)" '## Local gate' \
    "- 10:06 $H pass {\"secrets\":\"pass\"}" '## Evidence' 'Round: self-review 1: no findings' \
    'Stop: self-review: tree unchanged' > "$rr/ship-$1/run.md"
}
green() { printf '[{"name":"build","status":"success"}]\n' > "$SHIP_FAKE/host_pr_checks.1.json"; }
admit_clean() { # admit_clean <slug>: rc of `gate admit clean` over a green answer at H
  printf '{"status":"green","head_sha":"%s","checks":[{"name":"build","status":"success"}]}\n' "$H" > "$work/ci.json"
  ( cd "$repo" && bash "$runfm" gate admit clean "$work/ci.json" --head "$H" --issue "$1" >/dev/null 2>&1 )
}
