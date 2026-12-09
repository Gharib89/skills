#!/usr/bin/env bash
# audit-ledger's recipe: the profile's `Audit isolation:` recipe run once in
# the worktree, what it prints recorded in the ledger and undone by clean, a
# network the recipe's undo already removed counted removed, and a profile
# without a recipe. Fakes and setup: tests/audit-ledger-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/audit-ledger-lib.sh
run() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-9 --scratchpad "$rec" 2>"$work/err" ); }
mkdir -p "$repo/docs/agents" "$repo/scripts"
profile() { printf '# Ship profile\n\n## Worktree\n\nCarry: None.\n%s\n\n## Verification\n\nNone.\n' "$1" > "$repo/docs/agents/ship.md"; }

profile 'Audit isolation: None.'
printf 'bridge\n' > "$fix/docker-network"
out=$(run recipe); rc=$?
check_rc "the recipe before the baseline is refused" 1 "$rc"
check "the refusal names the missing baseline" true "$(jq '.error | startswith("no before snapshot")' <<<"$out")"
run before >/dev/null
out=$(run recipe); rc=$?
check_rc "a profile without a recipe is no error" 0 "$rc"
check "no recipe: nothing is added, so the audit takes locks" '{"recipe":null,"added":[]}' "$out"
profile 'Audit isolation: ../elsewhere.sh'
out=$(run recipe); rc=$?
check_rc "a recipe path outside the worktree is refused" 1 "$rc"
check "the refusal says the path leaves the worktree" true "$(jq '.error | endswith("is not a path inside the worktree")' <<<"$out")"

# The recipe starts the audit's own database and prints what it created.
profile 'Audit isolation: scripts/isolate.sh'
cat > "$repo/scripts/isolate.sh" <<'EOF'
#!/bin/sh
echo "database audit_9 = scripts/drop-db.sh"
echo "env file, migration on the shared stack"
EOF
printf '#!/bin/sh\necho dropped > "$LEDGER_FIX/dropped"\n' > "$repo/scripts/drop-db.sh"
chmod +x "$repo/scripts/isolate.sh" "$repo/scripts/drop-db.sh"
out=$(run recipe); rc=$?
check_rc "the recipe runs" 0 "$rc"
check "each item it printed is a ledger entry" \
  "isolation:database audit_9 isolation:env file isolation:migration on the shared stack" \
  "$(jq -r '.added | join(" ")' <<<"$out")"
check "an item keeps the executable that undoes it" scripts/drop-db.sh \
  "$(jq -r '.entries[] | select(.id == "isolation:database audit_9") | .undo' "$rec/ship-audit-pr-9/ledger.json")"
out=$(run recipe); rc=$?
check_rc "a second recipe run is refused: the recipe would make a second database" 1 "$rc"

# The recipe's network shows up in the next snapshot; its undo removes it
# before clean reaches the network, so docker's removal fails on a name gone.
printf 'bridge\naudit-net\n' > "$fix/docker-network"
run after >/dev/null
printf 'bridge\n' > "$fix/docker-network"
printf 'audit-net\n' > "$fix/gone"
out=$(run clean); rc=$?
check "clean runs the recipe's undo" dropped "$(cat "$fix/dropped" 2>/dev/null)"
check "a network already gone is counted removed" true "$(jq '.removed | index("network:audit-net") != null' <<<"$out")"
check "a bare item is reported as not undone" '["isolation:env file","isolation:migration on the shared stack"]' "$(jq -c '[.cannot_undo[].id]' <<<"$out")"

# A failed removal stays undone while the listing still shows the name, or
# when the listing cannot be read: only a name seen gone counts removed.
for pr in 6 7; do
  mkdir -p "$rec/ship-audit-pr-$pr"; : > "$rec/ship-audit-pr-$pr/run.md"
  printf 'bridge\n' > "$fix/docker-network"
  ( cd "$repo" && bash "$mech" before --issue audit-pr-$pr --scratchpad "$rec" >/dev/null 2>&1 )
  printf 'bridge\nstuck-net\n' > "$fix/docker-network"
  ( cd "$repo" && bash "$mech" after --issue audit-pr-$pr --scratchpad "$rec" >/dev/null 2>&1 )
done
printf 'stuck-net\n' > "$fix/gone"
out=$( cd "$repo" && bash "$mech" clean --issue audit-pr-6 --scratchpad "$rec" 2>/dev/null ); rc=$?
check_rc "a failed removal of a name still listed fails clean" 1 "$rc"
check "the name still listed stays undone" true "$(jq '[.cannot_undo[].id] | index("network:stuck-net") != null' <<<"$out")"
rm "$fix/docker-network"
out=$( cd "$repo" && bash "$mech" clean --issue audit-pr-7 --scratchpad "$rec" 2>/dev/null ); rc=$?
check_rc "a failed removal with no listing fails clean" 1 "$rc"
check "an unreadable listing leaves the name undone" true "$(jq '[.cannot_undo[].id] | index("network:stuck-net") != null' <<<"$out")"
rm "$fix/gone"

# A recipe that fails adds nothing and names its output.
mkdir -p "$rec/ship-audit-pr-5"; : > "$rec/ship-audit-pr-5/run.md"
printf '#!/bin/sh\necho port 54322 taken; exit 4\n' > "$repo/scripts/isolate.sh"
( cd "$repo" && bash "$mech" before --issue audit-pr-5 --scratchpad "$rec" >/dev/null 2>&1 )
out=$( cd "$repo" && bash "$mech" recipe --issue audit-pr-5 --scratchpad "$rec" 2>/dev/null ); rc=$?
check_rc "a failing recipe is refused" 1 "$rc"
check "the refusal carries the recipe's output" 1 "$(jq -r .error <<<"$out" | grep -c 'port 54322 taken')"
check "a failing recipe adds no entry" 0 "$(jq '.entries | length' "$rec/ship-audit-pr-5/ledger.json")"
finish
