#!/usr/bin/env bash
# audit-ledger's clean on the cases it must refuse or report: bad Teardown
# items, a pid now running another command, a file that is not a ledger, an
# unsignalable process, a clean killed partway, and failed host reads and
# writes. Fakes and setup: tests/audit-ledger-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/audit-ledger-lib.sh
mkdir -p "$repo/docs/agents" "$repo/scripts"
printf '# Ship profile\n\n## Verification\n' > "$repo/docs/agents/ship.md"

# Teardown items cleanup must refuse or report: an absolute path, a path out of
# the worktree, an executable given arguments, a file that is not executable,
# and one that fails; a second Teardown line in the same block still parses.
mkdir -p "$rec/ship-audit-pr-4"; : > "$rec/ship-audit-pr-4/run.md"
cat >> "$repo/docs/agents/ship.md" <<'EOF'

### odd

Proves: p
Run: r
Teardown: abs = /bin/true, up = ../x.sh, args = scripts/ok.sh --force, plain = scripts/plain.txt, fails = scripts/fail.sh, dotted = scripts/a..b.sh
Teardown: second = scripts/ok.sh
EOF
printf '#!/bin/sh\nexit 0\n' > "$repo/scripts/ok.sh"
cp "$repo/scripts/ok.sh" "$repo/scripts/a..b.sh"
printf '#!/bin/sh\necho boom; exit 3\n' > "$repo/scripts/fail.sh"
printf 'not a script\n' > "$repo/scripts/plain.txt"
chmod +x "$repo/scripts/ok.sh" "$repo/scripts/a..b.sh" "$repo/scripts/fail.sh"
run4() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-4 --scratchpad "$rec" 2>/dev/null ); }
out=$(run4 teardown odd); rc=$?
check_rc "a block with two Teardown lines is read" 0 "$rc"
check "both lines' items are added" "abs args dotted fails plain second up" \
  "$(jq -r '[.added[] | sub("teardown:odd:"; "")] | sort | join(" ")' <<<"$out")"
# A process entry whose pid now runs another command line is left running.
( cd "$repo" && exec sleep 301 ) & other=$!
jq -c --arg p "$other" '.entries += [{id: "process:\($p)", kind: "process", name: $p, detail: "node server.js", pid: null, undo: null, source: "after", kept: false, removed: false}]' \
  "$rec/ship-audit-pr-4/ledger.json" > "$work/l4" && mv "$work/l4" "$rec/ship-audit-pr-4/ledger.json"
out=$(run4 clean); rc=$?
check_rc "an undo that did not land exits 1" 1 "$rc"
check "only the runnable executables count as removed" "teardown:odd:dotted teardown:odd:second" \
  "$(jq -r '.removed | sort | join(" ")' <<<"$out")"
why() { jq -r --arg i "$1" '.cannot_undo[] | select(.id == $i) | .why' <<<"$out"; }
check "an absolute path is refused" "undo command /bin/true is not a path inside the worktree" "$(why teardown:odd:abs)"
check "a path out of the worktree is refused" "undo command ../x.sh is not a path inside the worktree" "$(why teardown:odd:up)"
check "an item with arguments names the rule" \
  "undo command scripts/ok.sh --force is not an executable in the worktree (an item names one, with no arguments)" "$(why teardown:odd:args)"
check "a file that is not executable is reported" \
  "undo command scripts/plain.txt is not an executable in the worktree (an item names one, with no arguments)" "$(why teardown:odd:plain)"
check "a failing undo is reported with its output" "scripts/fail.sh failed: boom " "$(why teardown:odd:fails)"
check "a pid running another command is reported" "pid $other now runs another command; left running" "$(why "process:$other")"
check "that process is left running" true "$(kill -0 "$other" 2>/dev/null && echo true || echo false)"
kill "$other" 2>/dev/null

# A file that is not a ledger is refused by name, by every verb, and left as
# it was.
printf '[1]\n' > "$rec/ship-audit-pr-4/ledger.json"
for verb in before after list "teardown odd" "keep x" clean; do
  # shellcheck disable=SC2086 # the verb and its argument, split on purpose
  out=$( cd "$repo" && bash "$mech" $verb --issue audit-pr-4 --scratchpad "$rec" 2>/dev/null ); rc=$?
  check_rc "$verb on a file that is not a ledger is a tooling error" 2 "$rc"
  check "$verb names the file as no ledger" true "$(jq '.error | test("is not an audit ledger")' <<<"$out")"
done
check "the file that is not a ledger is left as it was" '[1]' "$(cat "$rec/ship-audit-pr-4/ledger.json")"

# A live process this user cannot signal (pid 1, as a non-root user) is
# reported, never counted removed. Skipped wherever pid 1 would take the
# signal (as root, or in a container whose init runs as this user).
if ! kill -0 1 2>/dev/null; then
  printf '{"before": {}, "entries": []}\n' > "$rec/ship-audit-pr-4/ledger.json"
  jq -c --arg a "$(ps -o args= -p 1)" '.entries += [{id: "process:1", kind: "process", name: "1", detail: $a, pid: null, undo: null, source: "after", kept: false, removed: false}]' \
    "$rec/ship-audit-pr-4/ledger.json" > "$work/l4" && mv "$work/l4" "$rec/ship-audit-pr-4/ledger.json"
  out=$(run4 clean); rc=$?
  check_rc "a process that cannot be signalled exits 1" 1 "$rc"
  check "it is reported, not removed" "cannot signal pid 1" \
    "$(jq -r '.cannot_undo[] | select(.id == "process:1") | .why | sub(":.*"; "")' <<<"$out")"
fi

# A clean killed partway keeps each removal that landed, so a rerun repeats
# none: the second teardown kills clean after the first one ran.
mkdir -p "$rec/ship-audit-pr-3"; : > "$rec/ship-audit-pr-3/run.md"
cat >> "$repo/docs/agents/ship.md" <<'EOF'

### cut

Proves: p
Run: r
Teardown: first = scripts/count.sh, second = scripts/kill-clean.sh
EOF
printf '#!/bin/sh\necho x >> count-ran\n' > "$repo/scripts/count.sh"
# Scoped to this test's own record root, so no other run's clean matches.
printf '#!/bin/sh\npkill -9 -f "audit-ledger.sh clean --issue audit-pr-3 --scratchpad %s"\nexit 1\n' "$rec" > "$repo/scripts/kill-clean.sh"
chmod +x "$repo/scripts/count.sh" "$repo/scripts/kill-clean.sh"
run3() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-3 --scratchpad "$rec" 2>/dev/null ); }
run3 teardown cut >/dev/null
{ run3 clean; } >/dev/null 2>&1
check "the removal before the kill is saved" true \
  "$(jq '.entries[] | select(.id == "teardown:cut:first") | .removed' "$rec/ship-audit-pr-3/ledger.json")"
printf '#!/bin/sh\nexit 0\n' > "$repo/scripts/kill-clean.sh"
out=$(run3 clean)
check "a rerun does not repeat a removal that landed" 1 "$(wc -l < "$repo/count-ran" | tr -d ' ')"
check "the rerun's report names what the killed clean removed" "teardown:cut:first teardown:cut:second" \
  "$(jq -r '.removed | sort | join(" ")' <<<"$out")"

# A host that cannot load stops clean before it removes anything.
mkdir -p "$rec/ship-audit-pr-2"; : > "$rec/ship-audit-pr-2/run.md"
run2() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-2 --scratchpad "$rec" 2>/dev/null ); }
run2 teardown cut >/dev/null
: > "$repo/count-ran"
out=$(SHIP_HOST_ADAPTER=$work/no-such-adapter.sh run2 clean --closes 5); rc=$?
check_rc "a host that cannot load is a tooling error" 2 "$rc"
check "nothing was removed before it" "" "$(cat "$repo/count-ran")"
check "the ledger marks nothing removed" 0 "$(jq '[.entries[] | select(.removed)] | length' "$rec/ship-audit-pr-2/ledger.json")"

# A failed issue read still prints the removal report, naming the read.
export SHIP_FAKE=$work/fake2; mkdir -p "$SHIP_FAKE"
: > "$SHIP_FAKE/host_issue_get.1.fail"; printf '{"status": 404}\n' > "$SHIP_FAKE/host_issue_get.1.json"
out=$(run3 clean --closes 5); rc=$?
check_rc "an issue that cannot be read exits 1" 1 "$rc"
check "the report still prints" '{"removed":["teardown:cut:first","teardown:cut:second"],"cannot_undo":[]}' "$(jq -c '{removed: (.removed | sort), cannot_undo}' <<<"$out")"
check "the failed read is named" true "$(jq '.issue.error | test("cannot read issue 5")' <<<"$out")"
check "a failed read writes nothing" host_issue_get "$(cut -f1 "$SHIP_FAKE/calls" | paste -sd' ')"

# A failed write names the host's answer in issue.error.
export SHIP_FAKE=$work/fake3; mkdir -p "$SHIP_FAKE"
printf '{"number":5,"state":"closed","assignees":["contrib"],"labels":["enhancement"]}\n' > "$SHIP_FAKE/host_issue_get.1.json"
: > "$SHIP_FAKE/host_issue_unassign.1.fail"; printf '403\n' > "$SHIP_FAKE/host_issue_unassign.1.status"
out=$(run3 clean --closes 5 2>/dev/null); rc=$?
check_rc "a failed unassign exits 1" 1 "$rc"
check "the failed unassign is named with the host's answer" true "$(jq '.issue.error | test("cannot unassign contrib: .*403")' <<<"$out")"
check "the issue is still read back" "host_issue_get host_issue_unassign host_issue_get" "$(cut -f1 "$SHIP_FAKE/calls" | paste -sd' ')"

# A real adapter prints a failed read's error on stderr; issue.error carries it.
export SHIP_FAKE=$work/fake4; mkdir -p "$SHIP_FAKE"
printf '. %q\nhost_issue_get() { echo "gh: Not Found (HTTP 404)" >&2; return 1; }\n' "$PWD/tests/host-fake.sh" > "$work/stderr-adapter.sh"
out=$(SHIP_HOST_ADAPTER=$work/stderr-adapter.sh run3 clean --closes 5 2>/dev/null)
check "a failed read carries the adapter's stderr" true "$(jq '.issue.error | test("HTTP 404")' <<<"$out")"

finish
