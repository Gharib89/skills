#!/usr/bin/env bash
# One reviewer grammar: `close 7` and `gate clean` read a reviewer's Round and
# Stop lines through the same jq defs (lib/review-grammar.sh). Each row is the
# evidence lines, the profile's reviewers and the verdict wanted from each reader
# on one named reviewer: `ok` (it names no gap or hold) or a fragment of the one
# it names. Each row also asserts that the two readers agree, both accepting the
# reviewer or both refusing or holding it, unless the row is marked `diverge:
# <reason>`: an unmarked disagreement fails, and so does a marked row whose
# readers have come to agree. The PR head is B, a child commit of A, so `@A` is
# a stamp that no longer covers the head and `@B` one that does.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/run-file-lib.sh

tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
rfm=$PWD/skills/ship-run/scripts/run-file.sh
report=$tmp/report.md; printf 'Findings: none\n' > "$report"

head_of_profile() { # head_of_profile <reviewers section>: a profile with that section
  cat <<PROFILE
## PR
Merge: on-clean-gate

## CI
Legs:
  test: prove the change

## Reviewers
$1
PROFILE
}
one=$(head_of_profile '### primary
Trigger: on-request
Cap: 2
Fallback-for: None.')
two=$(head_of_profile '### primary
Trigger: on-request
Cap: 2
Fallback-for: None.
### fallback
Trigger: on-request
Cap: 2
Fallback-for: primary')
odd=$(head_of_profile '### Copilot (rules)
Trigger: on-request
Cap: 2
Fallback-for: None.')

n=0
# row <case> <profile> <phase 7 names> <reviewer> <close 7 wants> <gate clean wants> <agree | diverge: <reason>> <evidence line>...
row() {
  local name=$1 prof=$2 names=$3 rev=$4 want7=$5 wantg=$6 agreement=$7 repo a b rf out err held lines ci e v7 vg
  shift 7
  n=$((n + 1)); repo=$tmp/repo$n
  mkdir -p "$repo/docs/agents"
  git init -q -b main "$repo"
  printf '%s\n' "$prof" > "$repo/docs/agents/ship.md"
  a=$(run_file_commit_profile "$repo" "$tmp/origin$n.git") || { echo "fixture: no profile commit" >&2; exit 2; }
  printf 'x\n' > "$repo/x.txt"
  git -C "$repo" add x.txt
  git -C "$repo" -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -q -m child
  git -C "$repo" push -q origin HEAD:refs/heads/main
  b=$(git -C "$repo" rev-parse HEAD)
  rf=$(cd "$repo" && bash "$rfm" init "g$n" --scratchpad "$tmp/sp" --reviewers "$names" \
    --state 0=done --state 1=done --state 2=done --state 3=done --state 4=done --state 5=done --state 6=done --state 7=open | jq -r .run_file)
  for e; do e=${e//@A/$a}; e=${e//@B/$b}; e=${e//@R/$report}; printf '%s\n' "$e" >> "$rf"; done
  ci=$tmp/ci$n.json
  jq -n --arg h "$b" '{status: "green", head_sha: $h, checks: [{name: "test", status: "success"}], legs: ["test"], missing_legs: [], failing: [], non_leg_failing: [], unlisted: [], waited_s: 0}' > "$ci"

  out=$(cd "$repo" && bash "$rfm" close 7 --file "$rf" 2>/dev/null)
  err=$(jq -r '.error // empty' <<<"$out" 2>/dev/null)
  lines=$(sed 's/^phase 7 cannot close: //; s/; /\n/g' <<<"$err" | awk -v n="$rev" '
    index($0, "Stop line for " n " ") == 1 || index($0, "no Stop line for " n ":") == 1 \
      || index($0, "no Round line for " n ":") == 1 || index($0, n " stopped after") == 1 \
      || index($0, "reviewer name \047" n "\047") == 1')
  if [ "$want7" = ok ]; then check "$name: close 7 has no gap for $rev" "" "$lines"
  else check "$name: close 7 gaps $rev on '$want7'" yes "$(grep -qF -- "$want7" <<<"$lines" && echo yes || echo no)"; fi

  held=$(cd "$repo" && bash "$rfm" gate clean "$ci" --head "$b" --file "$rf" 2>/dev/null | jq -r --arg r "reviewer $rev: " '.held_by[] | select(startswith($r))')
  if [ "$wantg" = ok ]; then check "$name: gate clean has no hold for $rev" "" "$held"
  else check "$name: gate clean holds $rev on '$wantg'" yes "$(grep -qF -- "$wantg" <<<"$held" && echo yes || echo no)"; fi

  v7=accepts; [ -z "$lines" ] || v7=refuses
  vg=accepts; [ -z "$held" ] || vg=refuses
  case $agreement in
    agree) check "$name: close 7 and gate clean agree on $rev" "$v7" "$vg" ;;
    "diverge: "?*) check "$name: the marked divergence still holds for $rev (${agreement#diverge: })" yes "$([ "$v7" != "$vg" ] && echo yes || echo no)" ;;
    *) echo "row $name: agreement is '$agreement', not agree or diverge: <reason>" >&2; exit 2 ;;
  esac
}

row 'a settled tree unchanged at the head' "$one" primary primary ok ok agree \
  'Round: primary 1: clean' 'Stop: primary: tree unchanged at @B'
row 'a tree unchanged at a parent of the head' "$one" primary primary ok 'does not cover head' 'diverge: close 7 checks the stop is well formed, the gate whether its stamp covers the head' \
  'Round: primary 1: clean' 'Stop: primary: tree unchanged at @A'
row 'no reviewed commit with a round' "$one" primary primary ok 'no reviewed commit' 'diverge: a well-formed holding stop closes the phase and holds the gate for the human' \
  'Round: primary 1: 1 finding, fixed' 'Stop: primary: no reviewed commit'
row 'no reviewed commit without a round' "$one" primary primary 'no Round line for primary' 'no reviewed commit' agree \
  'Stop: primary: no reviewed commit'
row 'a spent cap and a fallback never invoked' "$two" 'primary, fallback' fallback 'owes a fallback round' 'reviewer fallback: not invoked' agree \
  'Round: primary 1: fixed' 'Round: primary 2: fixed' 'Stop: primary: cap at @B' 'Stop: fallback: not invoked: primary reviewed' 'Past-cap: primary: tree unchanged at @B: local review @R: no findings'
row 'a settled primary and a fallback never invoked' "$two" 'primary, fallback' fallback ok ok agree \
  'Round: primary 1: clean' 'Stop: primary: tree unchanged at @B' 'Stop: fallback: not invoked: primary reviewed'
row 'a not-invoked fallback of a primary with no stop' "$two" 'primary, fallback' fallback 'says primary reviewed' ok 'diverge: close 7 is stricter on a not-invoked line whose primary has no stop, inline lane or not invoked' \
  'Stop: fallback: not invoked: primary reviewed'
row 'a primary not reviewed and its fallback settled' "$two" 'primary, fallback' fallback ok ok agree \
  'Stop: primary: not reviewed' 'Round: fallback 1: clean' 'Stop: fallback: tree unchanged at @B'
row 'a re-raised declined round with tree unchanged' "$one" primary primary 're-raised declined' 're-raised declined' agree \
  'Round: primary 1: re-raised declined: a finding' 'Stop: primary: tree unchanged at @B'
row 'a stop inside a fence' "$one" primary primary 'no Stop line for primary' 'reviewer primary: missing stop' agree \
  'Round: primary 1: clean' '```' 'Stop: primary: tree unchanged at @B' '```'
row 'a last round line that is not well formed' "$one" primary primary 'no Round line for primary' 'no dispositioned round' agree \
  'Round: primary 1: clean' 'Round: primary 2:' 'Stop: primary: tree unchanged at @B'
row 'a reviewer name outside the allowed set' "$odd" 'Copilot (rules)' 'Copilot (rules)' '^[A-Za-z0-9][A-Za-z0-9 ._-]*$' ok 'diverge: close 7 reads the row as names, the gate the profile heading preflight refuses' \
  'Round: Copilot (rules) 1: clean' 'Stop: Copilot (rules): tree unchanged at @B'

finish
