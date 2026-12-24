#!/usr/bin/env bash
# update-pr-body makes no host write when the body it would publish equals the
# body the host already holds (#1345): the write would change nothing, and the
# answer says `changed: false`, which tells the caller no `edited` workflow
# re-fired (#1653). A changed body still writes and answers `changed: true`.
# A preamble that cannot be rewritten makes no write either.
# Driven over the Host fake (tests/host-fake.sh) in a throwaway checkout whose
# origin names GitHub.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$repo" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git

mech() { ( cd "$repo" && bash "$scripts/update-pr-body.sh" "$@" ); }
wrote() { if grep -q '^host_pr_set_body' "$SHIP_FAKE/calls" 2>/dev/null; then echo yes; else echo no; fi; }
hold() { printf '{"number":7,"body":"## Summary\\n\\nsame\\n\\n## Review\\n\\n%s\\n","head_sha":"x"}\n' "$1" > "$SHIP_FAKE/host_pr_get.1.json"; }

printf 'current review\n' > "$work/review"

rm -f "$SHIP_FAKE"/*; hold 'current review'
out=$(mech 7 --section Review --body-file "$work/review" 2>/dev/null); rc=$?
check_rc "a section already matching exits 0" 0 "$rc"
check "and makes no host write" no "$(wrote)"
check "and answers in the usual shape" \
  '{"pr":7,"section":"Review","replaced":true,"created":false,"changed":false,"sections":["Summary","Review"]}' \
  "$(jq -c . <<<"$out")"

printf 'same\n' > "$work/pre"
rm -f "$SHIP_FAKE"/*
printf '{"number":7,"body":"same\\n\\n## Review\\n\\nx\\n","head_sha":"x"}\n' > "$SHIP_FAKE/host_pr_get.1.json"
out=$(mech 7 --preamble --body-file "$work/pre" 2>/dev/null); rc=$?
check_rc "a preamble already matching exits 0" 0 "$rc"
check "and makes no host write" no "$(wrote)"
check "and answers changed false" false "$(jq -r .changed <<<"$out")"

rm -f "$SHIP_FAKE"/*; hold 'old review'
out=$(mech 7 --section Review --body-file "$work/review" 2>/dev/null); rc=$?
check_rc "a changed section exits 0" 0 "$rc"
check "and still writes" yes "$(wrote)"
check "and answers changed true" true "$(jq -r .changed <<<"$out")"

# A preamble that could not be read is not published: the rewrite would drop the
# closing line. The awk on PATH fails only the one program that prints up to the
# first heading, then only the closing-line read's.
mkdir "$work/bin"; real=$(command -v awk)
printf '#!/usr/bin/env bash\ncase "$*" in *"$BREAK"*) exit 2 ;; esac\nexec %q "$@"\n' "$real" > "$work/bin/awk"
chmod +x "$work/bin/awk"
printf 'new\n' > "$work/pre"
for part in '&& /^## / { exit }' 'if (_fenced) exit 1'; do
  rm -f "$SHIP_FAKE"/*
  printf '{"number":7,"body":"Closes #76\\n\\n## Review\\n\\nx\\n","head_sha":"x"}\n' > "$SHIP_FAKE/host_pr_get.1.json"
  out=$(BREAK=$part PATH=$work/bin:$PATH mech 7 --preamble --body-file "$work/pre" 2>/dev/null); rc=$?
  check_rc "awk failing on '$part' is tooling" 2 "$rc"
  check "and it says so" "cannot rewrite PR 7's preamble" "$(jq -r .error <<<"$out")"
  check "and makes no host write" no "$(wrote)"
done
finish
