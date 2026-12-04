#!/usr/bin/env bash
# setup-skills' codex-hook mechanic: it writes the Codex hook file that runs
# ship-run's merge-form guard into a consumer checkout, merging into a file the
# owner already has, and a rerun changes nothing.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

hook=skills/setup-skills/scripts/codex-hook.sh
template=skills/setup-skills/codex-hooks.json
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

# This repo's own Codex hook file is the template, so the guard entry has one source.
check "this repo's .codex/hooks.json is the template" same "$(cmp -s .codex/hooks.json "$template" && echo same)"

# A checkout with no hook file gets the template.
mkdir -p "$work/a"
check "an absent file is created" created "$(bash "$hook" "$work/a" | jq -r .action)"
check "it is the template, byte for byte" same "$(cmp -s "$work/a/.codex/hooks.json" "$template" && echo same)"
check "a rerun writes nothing" unchanged "$(bash "$hook" "$work/a" | jq -r .action)"

# A file holding the owner's own hooks keeps them, and gains the guard once.
mkdir -p "$work/b/.codex"
jq -n '{hooks: {PreToolUse: [{matcher: "Edit", hooks: [{type: "command", command: "lint-it"}]}],
  Stop: [{hooks: [{type: "command", command: "say-done"}]}]}, other: 1}' > "$work/b/.codex/hooks.json"
check "an existing file is merged" merged "$(bash "$hook" "$work/b" | jq -r .action)"
f=$work/b/.codex/hooks.json
check "the owner's PreToolUse hook survives" lint-it "$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Edit") | .hooks[0].command' "$f")"
check "the owner's other events and keys survive" "say-done 1" "$(jq -r '"\(.hooks.Stop[0].hooks[0].command) \(.other)"' "$f")"
check "the guard entry is the template's" true \
  "$(jq --slurpfile t "$template" '[.hooks.PreToolUse[] | select(.matcher == "Bash")] == $t[0].hooks.PreToolUse' "$f")"
cp "$f" "$work/b.first"
check "a rerun of the merge writes nothing" unchanged "$(bash "$hook" "$work/b" | jq -r .action)"
check "and leaves the file byte-identical" same "$(cmp -s "$f" "$work/b.first" && echo same)"

# An older guard entry is replaced, not duplicated.
jq '.hooks.PreToolUse[1].hooks[0].command = "old ship-run/hooks/merge-form-guard.sh call"' "$work/b.first" > "$f"
chmod 640 "$f"
check "a stale guard entry is merged over" merged "$(bash "$hook" "$work/b" | jq -r .action)"
check "the merge leaves no temporary file" '' "$(find "$work/b/.codex" -name 'hooks.json.*')"
check "and keeps the file's mode" 640 "$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")"
check "and leaves one guard entry" 1 "$(jq '[.. | .command? // empty | select(test("merge-form-guard"))] | length' "$f")"

# A file that is not JSON is never overwritten.
mkdir -p "$work/c/.codex" && printf 'not json' > "$work/c/.codex/hooks.json"
out=$(bash "$hook" "$work/c" 2>/dev/null); rc=$?
check_rc "an unreadable file exits 1" 1 "$rc"
check "its error names the file" yes "$(grep -q "$work/c/.codex/hooks.json" <<<"$(jq -r .error <<<"$out")" && echo yes || echo no)"
check "and leaves it as it was" 'not json' "$(cat "$work/c/.codex/hooks.json")"

printf '{"hooks": []}' > "$work/c/.codex/hooks.json"
out=$(bash "$hook" "$work/c" 2>/dev/null); rc=$?
check_rc "a hooks field that is no object exits 1" 1 "$rc"
check "its error names the field" yes "$(grep -q 'hooks.PreToolUse' <<<"$(jq -r .error <<<"$out")" && echo yes || echo no)"
printf '{"hooks": {"PreToolUse": [{"hooks": 1}]}}' > "$work/c/.codex/hooks.json"
out=$(bash "$hook" "$work/c" 2>/dev/null); rc=$?
check_rc "a group whose hooks is no array exits 1" 1 "$rc"
check "its error names the groups' hooks" yes "$(grep -q 'each with a hooks array' <<<"$(jq -r .error <<<"$out")" && echo yes || echo no)"
printf '{"hooks": {"PreToolUse": [{"hooks": ["x", 1]}]}}' > "$work/c/.codex/hooks.json"
out=$(bash "$hook" "$work/c" 2>/dev/null); rc=$?
check_rc "a hook entry that is no object exits 1" 1 "$rc"
check "its error names the hook objects" yes "$(grep -q 'hooks array of objects' <<<"$(jq -r .error <<<"$out")" && echo yes || echo no)"

# A guard hook sharing a group with the owner's own hook: the owner's stays.
mkdir -p "$work/d/.codex"
jq --slurpfile t "$template" '{hooks: {PreToolUse: [{matcher: "Bash",
  hooks: ([{type: "command", command: "mine"}] + $t[0].hooks.PreToolUse[0].hooks)}]}}' -n > "$work/d/.codex/hooks.json"
check "a guard sharing the owner's group is merged" merged "$(bash "$hook" "$work/d" | jq -r .action)"
check "the owner's hook in that group survives" mine "$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$work/d/.codex/hooks.json")"
check "and the rerun writes nothing" unchanged "$(bash "$hook" "$work/d" | jq -r .action)"

check_rc "a bare call exits 2" 2 "$(bash "$hook" >/dev/null 2>&1; echo $?)"

finish
