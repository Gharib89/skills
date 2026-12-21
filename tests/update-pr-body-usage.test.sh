#!/usr/bin/env bash
# update-pr-body's guards: the usage line, an unknown flag, the two body-address
# flags, and the body file whose fence state ends open. Every case here is
# malformed, so the guard answers before `ship_load_host` and nothing reaches a
# host.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

m=skills/ship-run/scripts/update-pr-body.sh
usage='usage: update-pr-body <pr> (--section <name> [--drop-records] | --preamble) --body-file <path> [--section <name> [--drop-records] --body-file <path>]...'
# A readable file, so only the flag under test is what refuses the call.
body=$(mktemp); open_fence=$(mktemp); heading=$(mktemp)
# The Host fake stands behind the guards, so a guard that lets a call through,
# as one does with its fix reverted, reaches no real host.
fake=$(mktemp -d); export SHIP_FAKE=$fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
trap 'rm -rf "$body" "$open_fence" "$heading" "$fake"' EXIT

err() { bash "$m" "$@" 2>/dev/null | jq -r '.error'; }
rc()  { bash "$m" "$@" >/dev/null 2>&1; echo $?; }

check "an unknown flag is named" 'unknown flag: --body' "$(err 7 --body x)"

# The two ways to address the body are exclusive: a call carrying both asks for
# two different rewrites of the same body, and a call carrying neither says
# nothing about which part of it to replace.
check "both address flags is the usage error" "$usage" \
  "$(err 7 --section Review --preamble --body-file "$body")"
check_rc "both address flags is tooling" 2 "$(rc 7 --section Review --preamble --body-file "$body")"
check "neither address flag is the usage error" "$usage" "$(err 7 --body-file "$body")"
check_rc "neither address flag is tooling" 2 "$(rc 7 --body-file "$body")"

# --drop-records drops a section's old records, and a preamble has none to drop.
check "--drop-records with --preamble is the usage error" "$usage" \
  "$(err 7 --preamble --drop-records --body-file "$body")"
check_rc "--drop-records with --preamble is tooling" 2 "$(rc 7 --preamble --drop-records --body-file "$body")"

# A flag where a flag's value belongs: without the guard `--preamble` is the
# section name, so the call is accepted and the exclusion it breaks never fires.
check "a flag in the section slot is the usage error" "$usage" \
  "$(err 7 --section --preamble --body-file "$body")"
check_rc "a flag in the section slot is tooling" 2 "$(rc 7 --section --preamble --body-file "$body")"
check "a flag in the body-file slot is the usage error" "$usage" \
  "$(err 7 --section Review --body-file --preamble)"

# Several --section groups are one write, so each needs its own name and file,
# and a section named twice would lose its first file without a word.
check "a second --section with no body file is the usage error" "$usage" \
  "$(err 7 --section Review --body-file "$body" --section Verification)"
check_rc "a second --section with no body file is tooling" 2 \
  "$(rc 7 --section Review --body-file "$body" --section Verification)"
check "a second --body-file with no section is the usage error" "$usage" \
  "$(err 7 --section Review --body-file "$body" --body-file "$body")"
check "a preamble beside a complete section group is the usage error" "$usage" \
  "$(err 7 --section Review --body-file "$body" --preamble --body-file "$body")"
check "a blank section name is the usage error" "$usage" "$(err 7 --section ' ' --body-file "$body")"
# --drop-records deletes records, so with several groups a position that could
# name either neighbour is refused rather than guessed.
loose='--drop-records goes between its --section and --body-file when a call writes several sections'
check "a --drop-records between two groups is refused" "$loose" \
  "$(err 7 --section Review --body-file "$body" --drop-records --section Notes --body-file "$body")"
check "a --drop-records before the first of two groups is refused" "$loose" \
  "$(err 7 --drop-records --section Review --body-file "$body" --section Notes --body-file "$body")"
check_rc "a misplaced --drop-records is tooling" 2 \
  "$(rc 7 --section Review --body-file "$body" --drop-records --section Notes --body-file "$body")"
check "a section named twice is refused, trailing blanks aside" \
  'section named twice in one call: Review' \
  "$(err 7 --section Review --body-file "$body" --section 'Review ' --body-file "$body")"
check_rc "a section named twice is tooling" 2 \
  "$(rc 7 --section Review --body-file "$body" --section 'Review ' --body-file "$body")"

printf 'a lede\n\n## Summary\n' > "$heading"

# The preamble is what sits above the first heading, so a heading in the file
# opens a section, and the carried closing line then lands inside it.
check "a preamble file carrying a heading is refused" \
  'preamble body file carries a `## ` heading: the preamble ends at the first one' \
  "$(err 7 --preamble --body-file "$heading")"
check_rc "a heading in a preamble file is tooling" 2 "$(rc 7 --preamble --body-file "$heading")"

# A heading with no text is the one most likely to be a typo, and it is also the
# one whose heading TEXT is empty, so the refusal counts the headings rather
# than reading them.
printf 'a lede\n\n## \n' > "$heading"
check "a preamble file carrying an empty heading is refused too" \
  'preamble body file carries a `## ` heading: the preamble ends at the first one' \
  "$(err 7 --preamble --body-file "$heading")"

printf '## Summary\n\n```diff\n- before\n+ after\n' > "$open_fence"

# Run #121: two Summary rewrites on an unclosed Shape fence swallowed four
# sections, and the verdict still said `replaced: true`. The refusal names the
# fence so the caller can close it rather than hunt for it.
check "a body file whose fence ends open is refused, naming the fence" \
  'body file ends inside an unclosed fence or <details> record (line 3: ```)' \
  "$(err 7 --section Summary --body-file "$open_fence")"
check_rc "an unclosed fence is tooling, not a failed update" \
  2 "$(rc 7 --section Summary --body-file "$open_fence")"

check "an unclosed fence in a later group is refused too" \
  'body file ends inside an unclosed fence or <details> record (line 3: ```)' \
  "$(err 7 --section Review --body-file "$body" --section Summary --body-file "$open_fence")"

# The preamble file takes the same rule: an open fence there inverts the state
# for the whole body under it, which is the same swallowed sections.
check "a preamble file whose fence ends open is refused too" \
  'body file ends inside an unclosed fence or <details> record (line 3: ```)' \
  "$(err 7 --preamble --body-file "$open_fence")"
check_rc "an unclosed preamble fence is tooling" 2 "$(rc 7 --preamble --body-file "$open_fence")"

finish
