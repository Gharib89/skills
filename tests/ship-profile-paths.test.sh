#!/usr/bin/env bash
# This repo's own ship profile, docs/agents/ship.md: the `Paths:` lines of the
# Verifications that prove a skill's scripts, put through the clean gate over a
# scratch history. A pass outlives a commit to a document and goes stale on a
# commit to any file it proves, and between them those lines leave no script out.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/run-file-lib.sh
source skills/ship-run/scripts/_lib.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
root=$PWD
repo=$tmp/repo f=$tmp/records/ship-paths/run.md
mkdir -p "$repo/docs/agents" "$tmp/records/ship-paths"
g() { git -C "$repo" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }

names='github-mechanics ado-mechanics herdr-live'
verifications=$(ship_verifications < docs/agents/ship.md) || exit 2
paths_of() { jq -r --arg n "$1" '.[] | select(.name == $n) | .paths // ""' <<<"$verifications"; }

# The three entries' real `Paths:` lines, in a profile with nothing else to hold the gate.
{ printf '## PR\nMerge: on-clean-gate\n\n## CI\nLegs:\n  test: prove the change\n\n## Reviewers\n\nNone.\n\n## Verification\n'
  for n in $names; do printf '### %s\nAlso proven by CI: None.\nPaths: %s\n' "$n" "$(paths_of "$n")"; done
} > "$repo/docs/agents/ship.md"
git init -q -b main "$repo"
mkdir -p "$repo/skills/ship-run" "$repo/skills/drive-session" "$repo/tests"
cp -r skills/ship-run/scripts skills/ship-run/reference "$repo/skills/ship-run/"
cp -r skills/drive-session/scripts "$repo/skills/drive-session/"
cp tests/herdr-fake.sh "$repo/tests/"
g add -A
stamp=$(run_file_commit_profile "$repo" "$tmp/origin.git") || exit 2

stale() { # <changed file>: the Verifications a commit to it, made after their pass, leaves stale
  local head n
  g checkout -q --detach "$stamp"; echo changed >> "$repo/$1"; g add -A; g commit -q -m change
  head=$(g rev-parse HEAD)
  { printf -- '- [x] 4 · Docs-sync + self-review (10:00→10:05)\nRound: self-review 1: no findings\nStop: self-review: tree unchanged\n## Verification results\n'
    for n in $names; do printf -- '- %s: pass at %s\n' "$n" "$stamp"; done
    printf '## Local gate\n- 10:00 %s pass {"tests":"pass","secrets":"pass"}\n' "$head"
  } > "$f"
  jq -n --arg h "$head" '{status: "green", head_sha: $h, checks: [{name: "test", status: "success"}], legs: ["test"], missing_legs: [], failing: [], non_leg_failing: [], unlisted: [], waited_s: 0}' > "$tmp/ci.json"
  (cd "$repo" && bash "$root/skills/ship-run/scripts/run-file.sh" gate clean "$tmp/ci.json" --head "$head" --file "$f" 2>/dev/null) \
    | jq -r 'if .clean then "none" else [.held_by[] | sub("^verification (?<n>[^:]+): pass at .*, which does not cover head .*$"; "\(.n)")] | join(" ") end'
}
s=skills/ship-run/scripts
check "a document changed after the pass leaves every pass standing" none "$(stale docs/notes.md)"
check "and so does Ship's own prose" none "$(stale skills/ship-run/reference/verify.md)"
check "the shared loader makes both adapters' passes stale" 'github-mechanics ado-mechanics' "$(stale $s/_lib.sh)"
check "and so does a shared library" 'github-mechanics ado-mechanics' "$(stale $s/lib/host.sh)"
check "a mechanic makes only the GitHub pass stale" github-mechanics "$(stale $s/merge.sh)"
check "and so does a mechanic's own part" github-mechanics "$(stale $s/poll-pr.d/loop.sh)"
check "a part of the GitHub adapter makes only its pass stale" github-mechanics "$(stale $s/host/github.d/prs.sh)"
check "the Azure DevOps adapter's entry file makes only its pass stale" ado-mechanics "$(stale $s/host/ado.sh)"
check "and so does a part of it" ado-mechanics "$(stale $s/host/ado.d/prs.sh)"
check "drive-session's library makes only the Herdr pass stale" herdr-live "$(stale skills/drive-session/scripts/_lib.sh)"
check "and so does the fake it is held to" herdr-live "$(stale tests/herdr-fake.sh)"

# A script no line names would change with its pass still standing.
globs=$(for n in $names; do paths_of "$n"; done | paste -sd, -)
unproven() { # <comma-separated globs>: the scripts none of them matches
  local specs=() p proven all
  while IFS= read -r p; do specs+=("$p"); done < <(ship_glob_specs glob "$1")
  all=$(git ls-files -- "$s" skills/drive-session/scripts) && [ -n "$all" ] && [ "${#specs[@]}" -gt 0 ] \
    && proven=$(git ls-files -- "${specs[@]}") || { echo 'unreadable'; return; }
  grep -vxFf <(printf '%s\n' "$proven") <<<"$all"
}
check "every script of both skills is on some Verification's Paths:" "" "$(unproven "$globs")"
check "and the scripts of a glob taken out are named, past a trailing comma" "$(git ls-files -- skills/drive-session/scripts)" \
  "$(unproven "$(paths_of github-mechanics), $(paths_of ado-mechanics),")"
check "and an empty list of globs proves nothing" unreadable "$(unproven '')"
finish
