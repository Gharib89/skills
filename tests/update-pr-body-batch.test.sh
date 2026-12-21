#!/usr/bin/env bash
# update-pr-body with several --section groups makes one host read and one host
# write (#1653), so sections ready together fire the workflows that trigger on
# `edited` once. Every other line, a folded record and the attribution footer
# included, survives as in a one-section write, and a refusal writes nothing.
# Driven over the Host fake (tests/host-fake.sh) in a throwaway checkout whose
# origin names GitHub.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$repo/docs/agents" "$SHIP_FAKE"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git

# The fake logs the body file's path, which the mechanic removes on exit, so a
# body checker that passes keeps a copy of what would be published.
printf '## PR\n\nTemplate: None.\nBody-check: check.sh\n' > "$repo/docs/agents/ship.md"
cat > "$repo/check.sh" <<EOF
#!/usr/bin/env bash
echo run >> "$work/checked"
cp "\$1" "$work/published"
! grep -q REFUSE "\$1" || { echo refused; exit 1; }
EOF
chmod +x "$repo/check.sh"

mech()  { ( cd "$repo" && bash "$scripts/update-pr-body.sh" "$@" 2>/dev/null ); }
calls() { cut -f1 "$SHIP_FAKE/calls" 2>/dev/null | paste -sd' '; }
reset() {
  rm -f "$SHIP_FAKE"/* "$work/checked" "$work/published"
  jq -n --arg b "$1" '{number: 7, body: $b, head_sha: "x"}' > "$SHIP_FAKE/host_pr_get.1.json"
}

old='Closes #7

## Why the change

because

## Verification

old proof

<details>
<summary>long part</summary>

## not a section

</details>

## Review

old review

<details>
<summary>old rounds</summary>
</details>

## Attribution

footer'
printf 'new proof\n' > "$work/verification"
printf 'new review\n' > "$work/review"
printf 'a note\n' > "$work/notes"

reset "$old"
out=$(mech 7 --section Verification --body-file "$work/verification" \
  --section Review --drop-records --body-file "$work/review"); rc=$?
check_rc "two sections in one call exit 0" 0 "$rc"
check "they make one read and one write" 'host_pr_get host_pr_set_body' "$(calls)"
check "the body checker runs once, on the final body" run "$(cat "$work/checked")"
check "the answer lists each edit, changed and the headings" \
  '{"pr":7,"edits":[{"section":"Verification","replaced":true,"created":false},{"section":"Review","replaced":true,"created":false}],"changed":true,"sections":["Why the change","Verification","Review","Attribution"]}' \
  "$(jq -c . <<<"$out")"
check "both sections are replaced, --drop-records reaches its own group alone, and the rest stands" \
  'Closes #7

## Why the change

because

## Verification

new proof

<details>
<summary>long part</summary>

## not a section

</details>

## Review

new review

## Attribution

footer' "$(cat "$work/published")"

# One call and one call per section publish the same body.
batched=$(cat "$work/published")
reset "$old"
mech 7 --section Verification --body-file "$work/verification" >/dev/null
reset "$(cat "$work/published")"
mech 7 --section Review --drop-records --body-file "$work/review" >/dev/null
check "the batch publishes what one call per section does" "$(cat "$work/published")" "$batched"

reset "$batched"
out=$(mech 7 --section Verification --body-file "$work/verification" \
  --section Review --body-file "$work/review"); rc=$?
check_rc "a batch already matching exits 0" 0 "$rc"
check "it makes no write" 'host_pr_get' "$(calls)"
check "and answers changed false" false "$(jq -r .changed <<<"$out")"

reset "$old"
out=$(mech 7 --body-file "$work/review" --section Review --body-file "$work/notes" --section Notes)
check "a group may name its file first, and an absent section is created" \
  '[{"section":"Review","replaced":true,"created":false},{"section":"Notes","replaced":false,"created":true}] true' \
  "$(jq -r '"\(.edits | tojson) \(.changed)"' <<<"$out")"
check "each file lands under its own section" 'new review|a note' \
  "$(awk '/^## /{h=$0} /^(new review|a note)$/{print h ": " $0}' "$work/published" \
    | sed -n 's/^## Review: \(new review\)$/\1/p; s/^## Notes: \(a note\)$/\1/p' | paste -sd'|')"

reset "$old"
mech 7 --section Review --body-file "$work/review" --drop-records >/dev/null; rc=$?
check_rc "one section takes --drop-records after its file" 0 "$rc"
check "and drops its records" 0 "$(grep -c 'old rounds' "$work/published")"

printf 'REFUSE\n' > "$work/bad"
reset "$old"
out=$(mech 7 --section Verification --body-file "$work/verification" --section Review --body-file "$work/bad"); rc=$?
check_rc "a batch the body checker refuses exits 1" 1 "$rc"
check "and writes none of its sections" 'host_pr_get' "$(calls)"

reset "$old"
out=$(mech 7 --section Review --body-file "$work/review" --section Notes --body-file "$work/absent"); rc=$?
check_rc "an unreadable file in a later group exits 2" 2 "$rc"
check "and reaches no host" '' "$(calls)"
finish
