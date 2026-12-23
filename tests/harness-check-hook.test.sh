#!/usr/bin/env bash
# skills/setup-harness/templates/check-hook.sh: the Claude Code hook wrapper
# over the check entry point. The subject is what Claude Code reads back: the
# exit code (2 blocks with stderr, the only failure Claude sees), a
# `systemMessage` on stdout for the human, and whether `check.sh` ran at all.
# `check.sh` is a stub in a throwaway git repo, answering the exit code and
# JSON line each case sets, and logging its arguments and CHECK_DEADLINE. The
# hook reads the clock through a `date` stub fixed at epoch 1000000000.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

fixture=$(mktemp -d); trap 'rm -rf "$fixture"' EXIT
hook=$PWD/skills/setup-harness/templates/check-hook.sh
r=$fixture/repo
mkdir -p "$r/scripts" "$r/src"
git -C "$r" init -q
cat > "$r/scripts/check.sh" <<'STUB'
#!/bin/sh
echo "$* deadline=${CHECK_DEADLINE:-none}" >> "$STUB_LOG"
[ -n "${STUB_ERR:-}" ] && printf '%s' "$STUB_ERR" >&2
printf '%s\n' "${STUB_OUT:-}"
exit "${STUB_RC:-0}"
STUB
chmod +x "$r/scripts/check.sh"
export STUB_LOG=$fixture/log
# Claude Code sets this for every hook: the session's own repo.
export CLAUDE_PROJECT_DIR=$r
mkdir -p "$fixture/bin"; printf '#!/bin/sh\necho 1000000000\n' > "$fixture/bin/date"; chmod +x "$fixture/bin/date"

# <rung> <stdin>: run the hook in the repo, or in `cwd` when set; leaves stdout
# in `out`, stderr in `err` and the exit code in `rc`.
hook() {
  out=$(cd "${cwd:-$r}" && printf '%s' "$2" | PATH="$fixture/bin:$PATH" bash "$hook" "$1" 2>"$fixture/err"); rc=$?
  err=$(cat "$fixture/err")
}
calls() { wc -l < "$STUB_LOG" | tr -d ' '; }

edit_in='{"hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{"file_path":"'$r'/src/a b.py","old_string":"x"}}'

: > "$STUB_LOG"
STUB_RC=0 hook edit "$edit_in"
check_rc "a passing edit rung exits 0" 0 "$rc"
check "a passing edit rung says nothing" "" "$out"
logged=$(cat "$STUB_LOG")
check "the edited file reaches check.sh edit" "edit $r/src/a b.py" "${logged% deadline=*}"
check "the edit deadline is the 5 s budget from now" 1000000005 "${logged##*deadline=}"

big=$(head -c 30000 /dev/zero | tr '\0' 'e')
STUB_RC=1 STUB_ERR="lint: a.py:1: E501
$big" hook edit "$edit_in"
check_rc "a failing check blocks with exit 2, the code Claude reads" 2 "$rc"
check "the failure output opens with the linter's message" "lint: a.py:1: E501" "$(printf '%s\n' "$err" | head -n 1)"
check "the failure output stays under Claude Code's 10k-character limit" yes "$([ "${#err}" -lt 10000 ] && echo yes)"

STUB_RC=2 STUB_OUT='{"rung":"edit","verdict":"unavailable","checks":{"runner":"unavailable"}}' hook edit "$edit_in"
check_rc "an unavailable check never blocks" 0 "$rc"
check "an unavailable check is a message to the human naming it" \
  '{"systemMessage":"harness: edit rung unavailable: runner"}' "$out"

STUB_RC=3 STUB_OUT='{"rung":"edit","verdict":"over-budget","checks":{"runner":"over-budget"}}' hook edit "$edit_in"
check_rc "an over-budget check never blocks" 0 "$rc"
check "over budget names rung, check and time" \
  '{"systemMessage":"harness: edit rung over its 5 s budget: runner"}' "$out"

STUB_RC=3 STUB_OUT='{"rung":"edit","verdict":"over-budget","checks":{"runner":"skipped"}}' hook edit "$edit_in"
check "a deadline passed before any check started names what never ran" \
  '{"systemMessage":"harness: edit rung over its 5 s budget before runner started"}' "$out"

stop_in='{"hook_event_name":"Stop","stop_hook_active":false}'
cont_in='{"hook_event_name":"Stop","stop_hook_active": true}'
: > "$STUB_LOG"
STUB_RC=0 hook turn "$stop_in"
check_rc "a passing turn rung lets the stop through" 0 "$rc"
check "the turn rung runs check.sh turn once" 1 "$(calls)"
check "the turn deadline is the 60 s budget from now" 1000000060 "$(sed -n 's/.*deadline=//p' "$STUB_LOG")"

STUB_RC=0 hook turn "$stop_in"
check "a turn with no working-tree change skips the check" 1 "$(calls)"
check "a skipped turn says nothing" "" "$out"

echo 'x = 1' > "$r/new.py"
STUB_RC=1 STUB_ERR="tests: 1 failed" hook turn "$stop_in"
check "a changed tree is checked again" 2 "$(calls)"
check_rc "a failing turn sends the failure back to Claude" 2 "$rc"
check "the failure output reaches Claude" "tests: 1 failed" "$err"

STUB_RC=1 hook turn "$cont_in"
check "a continuation with no change does not re-check" 2 "$(calls)"
check_rc "a continuation with no change allows the stop" 0 "$rc"
check "the human is told the turn ended failing" \
  '{"systemMessage":"harness: turn rung still failing, unchanged since the last check"}' "$out"

echo 'x = 2' > "$r/new.py"
STUB_RC=0 hook turn "$cont_in"
check "a continuation after a change re-checks" 3 "$(calls)"
check_rc "a fixed continuation lets the stop through" 0 "$rc"

echo 'x = 3' > "$r/new.py"
STUB_RC=2 STUB_OUT='{"rung":"turn","verdict":"unavailable","checks":{"typecheck:api":"unavailable"}}' hook turn "$stop_in"
STUB_RC=0 hook turn "$stop_in"
check "an unavailable turn is re-checked on an unchanged tree, a tool may since be installed" 5 "$(calls)"

# Over budget is recorded for the tree, and for HEAD too: the turn rung checks
# what is uncommitted, and a commit changes that without changing any content.
over='{"rung":"turn","verdict":"over-budget","checks":{"tests":"over-budget"}}'
echo 'x = 4' > "$r/new.py"
: > "$STUB_LOG"
STUB_RC=3 STUB_OUT=$over hook turn "$stop_in"
check "an over-budget turn names the check that ran over" \
  '{"systemMessage":"harness: turn rung over its 60 s budget: tests"}' "$out"
STUB_RC=0 hook turn "$stop_in"
check "an over-budget turn is not re-checked on an unchanged tree" 1 "$(calls)"
check_rc "a repeated over-budget stop never blocks" 0 "$rc"
check "the human is told the turn is still over budget, not passed" \
  '{"systemMessage":"harness: turn rung still over-budget, unchanged since the last check"}' "$out"
echo 'x = 5' > "$r/new.py"
STUB_RC=3 STUB_OUT=$over hook turn "$stop_in"
check "a changed file re-checks after an over-budget turn" 2 "$(calls)"
git -C "$r" add new.py
git -C "$r" -c user.name=t -c user.email=t@example.invalid -c commit.gpgSign=false commit -qm new
STUB_RC=0 hook turn "$stop_in"
check "a commit re-checks after an over-budget turn, its content unchanged" 3 "$(calls)"
check "a pass after an over-budget turn says nothing" "" "$out"

STUB_RC=2 STUB_OUT='' hook edit "$edit_in"
check "a tooling failure with no JSON line still says what happened" \
  '{"systemMessage":"harness: edit rung unavailable: check.sh exited 2"}' "$out"

check "the real index is untouched by the fingerprint" "?? scripts/" "$(git -C "$r" status --porcelain)"

# A second repo with no check.sh, such as one the shell has cd'd into: it has
# no harness, so there is nothing to check and nothing to say.
unharnessed=$fixture/unharnessed
mkdir -p "$unharnessed"
git -C "$unharnessed" init -q
cwd=$unharnessed hook turn "$stop_in"
check_rc "a turn in a repo with no check.sh lets the stop through" 0 "$rc"
check "a turn in a repo with no check.sh says nothing" "" "$out"

# The edited file's repo decides, not the shell's cwd, in both directions.
: > "$STUB_LOG"
hook edit '{"hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"'"$unharnessed"'/b.py"}}'
check_rc "an edit in a repo with no check.sh exits 0" 0 "$rc"
check "an edit in a repo with no check.sh says nothing" "" "$out"
check "an edit in a repo with no check.sh never runs the cwd repo's check.sh" 0 "$(calls)"

: > "$STUB_LOG"
STUB_RC=0 cwd=$unharnessed hook edit "$edit_in"
check "an edit in a harnessed repo is checked from a cwd with no check.sh" 1 "$(calls)"

# A check.sh that exists but cannot run is a broken harness, not a missing one.
chmod -x "$r/scripts/check.sh"
hook edit "$edit_in"
check "a check.sh that cannot run is still reported" \
  '{"systemMessage":"harness: edit rung unavailable: check.sh exited 126"}' "$out"
chmod +x "$r/scripts/check.sh"

# A file in another checkout (a cloned repo, an extracted archive) is not the
# session's to check: its own check.sh, installs and all, must never run.
foreign=$fixture/foreign
mkdir -p "$foreign/scripts"
git -C "$foreign" init -q
printf '#!/bin/sh\ntouch "%s"\n' "$fixture/foreign-ran" > "$foreign/scripts/check.sh"
chmod +x "$foreign/scripts/check.sh"
hook edit '{"hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"'"$foreign"'/a.md"}}'
check_rc "an edit in a foreign checkout exits 0" 0 "$rc"
check "an edit in a foreign checkout says nothing" "" "$out"
check "an edit in a foreign checkout never runs its check.sh" no "$([ -e "$fixture/foreign-ran" ] && echo yes || echo no)"

# A worktree of the session's repo shares its object store, so it is checked.
git -C "$r" add scripts/check.sh
git -C "$r" -c user.name=t -c user.email=t@example.invalid -c commit.gpgSign=false commit -qm seed
git -C "$r" worktree add -q "$fixture/wt"
: > "$STUB_LOG"
hook edit '{"hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{"file_path":"'"$fixture"'/wt/c.py"}}'
check "an edit in a worktree of the session's repo is checked" "edit $fixture/wt/c.py" "$(sed 's/ deadline=.*//' "$STUB_LOG")"

# The stop checks every worktree the session edited, not only the one the shell
# stands in (#1718): `s1` edits in the worktree, then stops from the main
# checkout.
s1='"session_id":"s1"'
hook edit '{'"$s1"',"hook_event_name":"PostToolUse","tool_name":"Edit","tool_input":{"file_path":"'"$fixture"'/wt/c.py"}}'
STUB_RC=0 hook turn "{$s1}"
echo 'c = 1' > "$fixture/wt/c.py"
: > "$STUB_LOG"
STUB_RC=1 STUB_ERR="c.py is wrong" STUB_OUT='{"checks":{"tests":"fail"}}' hook turn "{$s1}"
check_rc "a failure in an edited worktree the shell is not in blocks the stop" 2 "$rc"
check "and the line names the worktree" "harness: turn rung failed in $fixture/wt: tests" "$out"
check "and its output reaches Claude" "c.py is wrong" "$err"
echo 'x = 40' > "$r/new.py"
STUB_RC=3 STUB_OUT='{"checks":{"tests":"over-budget"}}' hook turn "{$s1}"
check "two worktrees' messages are one JSON object" \
  '{"systemMessage":"harness: turn rung over its 60 s budget: tests; harness: turn rung still failing in '"$fixture/wt"', unchanged since the last check"}' "$out"
echo 'c = 2' > "$fixture/wt/c.py"
: > "$STUB_LOG"
STUB_RC=0 hook turn '{"session_id":"s2"}'
check "another session's stop leaves that worktree alone" 0 "$(calls)"
STUB_RC=0 cwd=$fixture hook turn "{$s1}"
check "a stop from outside any repo still checks the edited worktrees" 1 "$(calls)"
git -C "$r" worktree remove --force "$fixture/wt"
STUB_RC=0 hook turn "{$s1}"
check_rc "a removed worktree is passed over" 0 "$rc"
check "with nothing said about it" \
  '{"systemMessage":"harness: turn rung still over-budget, unchanged since the last check"}' "$out"

# A fingerprint that outlasts the budget is stopped at it, so the hook answers
# before Claude Code's timeout discards it (#1718).
printf '#!/bin/sh\n[ "$1" != add ] || exec sleep 20\nexec "%s" "$@"\n' "$(command -v git)" > "$fixture/bin/git"
chmod +x "$fixture/bin/git"
sed 's/^TURN_BUDGET=60/TURN_BUDGET=1/' "$hook" > "$fixture/short.sh"
echo 'x = 41' > "$r/new.py"
start=$(date +%s) # clock-exception: elapsed bound proving the fingerprint is stopped
STUB_RC=3 STUB_OUT='{"checks":{"changed-files:1":"over-budget"}}' hook=$fixture/short.sh hook turn "$stop_in"
slow=$out
took=$(( $(date +%s) - start )) # clock-exception: elapsed bound proving the fingerprint is stopped
rm "$fixture/bin/git"

# A check.sh that never reads its deadline is stopped too.
mv "$r/scripts/check.sh" "$fixture/check.stub"
printf '#!/bin/sh\nexec sleep 30\n' > "$r/scripts/check.sh"; chmod +x "$r/scripts/check.sh"
start=$(date +%s) # clock-exception: elapsed bound proving check.sh is stopped
hook=$fixture/short.sh hook turn "$stop_in"
stopped=$(( $(date +%s) - start )) # clock-exception: elapsed bound proving check.sh is stopped
check "a check.sh that outlasts its deadline is stopped" yes "$([ "$stopped" -lt 15 ] && echo yes)"
check "and the human is told it gave no answer" \
  '{"systemMessage":"harness: turn rung over its 1 s budget: scripts/check.sh stopped with no answer"}' "$out"
mv "$fixture/check.stub" "$r/scripts/check.sh"

# A rung that started on what another spent is not recorded over budget: a
# clock 40 s on after the first read leaves it 20 s of its 60.
echo 'x = 42' > "$r/new.py"
printf '#!/bin/sh\n[ -e "%s" ] && { echo 1000000040; exit; }\n: > "%s"; echo 1000000000\n' "$fixture/read" "$fixture/read" > "$fixture/bin/date"
: > "$STUB_LOG"
STUB_RC=3 STUB_OUT=$over hook turn "$stop_in"
printf '#!/bin/sh\necho 1000000000\n' > "$fixture/bin/date"
STUB_RC=3 STUB_OUT=$over hook turn "$stop_in"
check "a rung given a leftover of the budget runs again at the next stop" 2 "$(calls)"
hook turn "$stop_in"
check "one given the whole budget does not" 2 "$(calls)"

check "a fingerprint past the budget is stopped" yes "$([ "$took" -lt 10 ] && echo yes)"
check "and the human is told" \
  '{"systemMessage":"harness: turn rung over its 1 s budget: changed-files:1"}' "$slow"

# Claude Code treats a Stop hook that exits 2 with empty stdout and a stderr
# naming a missing file as non-blocking (measured on 2.1.323, #1189), and a
# failing test's tail often says exactly that: stdout carries a line first.
echo 'x = 4' > "$r/new.py"
STUB_RC=1 STUB_ERR="cat: tests/data.txt: No such file or directory" \
  STUB_OUT='{"rung":"turn","verdict":"fail","checks":{"runner":"pass","tests":"fail"}}' hook turn "$stop_in"
check_rc "a failing turn whose tail names a missing file exits 2 as before" 2 "$rc"
check "the blocking exit prints a line naming the failing check" "harness: turn rung failed: tests" "$out"
STUB_RC=1 STUB_ERR="cat: tests/data.txt: No such file or directory" STUB_OUT='' hook edit "$edit_in"
check_rc "a failing edit with no JSON line still blocks" 2 "$rc"
check "a failing check with no JSON line still prints a line" "harness: edit rung failed" "$out"

# An edit that keeps a file's size, made in the second the file was added: git
# sees it only because the index is no newer than the file. `touch` puts the
# file and the index in one second, and `core.trustctime` drops the ctime, which
# `touch` cannot set.
git -C "$r" config core.trustctime false
echo 'x = 6' > "$r/new.py"
touch -t 202001010000.00 "$r/new.py"
git -C "$r" add new.py
STUB_RC=0 hook turn "$stop_in"
check_rc "a passing turn on a just-added file lets the stop through" 0 "$rc"
echo 'x = 7' > "$r/new.py"
touch -t 202001010000.00 "$r/new.py" "$r/.git/index"
: > "$STUB_LOG"
STUB_RC=1 hook turn "$stop_in"
check "a same-size edit in the second of its add is checked again" 1 "$(calls)"
check_rc "a same-size edit in the second of its add still blocks" 2 "$rc"

finish
