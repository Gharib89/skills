#!/usr/bin/env bash
# The run-file mechanic: the Run file's checklist, its flips and its timing
# arithmetic. Every case drives the mechanic against a scratch directory under
# the OS temp dir; the mechanic reaches no host.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

m=skills/ship-run/scripts/run-file.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT


out()  { bash "$m" "$@" 2>/dev/null; }
err()  { bash "$m" "$@" 2>/dev/null | jq -r '.error'; }
rc()   { bash "$m" "$@" >/dev/null 2>&1; echo $?; }

# `close 4` reads the checkout's diff, which here is the change under test. A
# case that needs only the flip runs it from a repo with no diff, with a copy of
# the mechanic; the gates themselves are `tests/run-file-gates.test.sh`'s.
quiet=$tmp/quiet-bin quietrepo=$tmp/quiet
mkdir -p "$quiet" "$quietrepo.origin"
cp -r skills/ship-run/scripts/run-file.sh skills/ship-run/scripts/_lib.sh skills/ship-run/scripts/lib "$quiet/"
git init -q --bare -b main "$quietrepo.origin"
git init -q -b main "$quietrepo"
git -C "$quietrepo" -c user.email=t@t -c user.name=t commit -q --allow-empty -m one
git -C "$quietrepo" remote add origin "$quietrepo.origin"
git -C "$quietrepo" push -q origin main 2>/dev/null
git -C "$quietrepo" remote set-head origin main
qout() { ( cd "$quietrepo" && bash "$quiet/run-file.sh" "$@" 2>/dev/null ); }
qrc()  { ( cd "$quietrepo" && bash "$quiet/run-file.sh" "$@" >/dev/null 2>&1 ); echo $?; }

# `open` refuses a phase over an earlier one never flipped, so a fixture that
# opens a later phase first marks the phases below it done.
done_below2=(--state "0=done" --state "1=done")

# --- init ----------------------------------------------------------------------

f=$(out init 192 --scratchpad "$tmp" \
      --tripwires 'None' \
      --verifications 'github-mechanics' \
      --reviewers 'copilot (on-request), claude (on-request)' \
      --legs 'None' | jq -r '.run_file')

check "init writes the Run file under a directory of its own" \
  "$tmp/ship-192/run.md" "$f"

check "init writes exactly ten checklist lines" \
  10 "$(grep -c '^- \[ \] ' "$f")"

check "the fixed wording, with the profile tails substituted" \
  '- [ ] 0 · Isolate: preflight, read the issue, worktree (or in place) on a fresh branch off the default
- [ ] 1 · Understand: derive success, claim, apply spec precedence
- [ ] 2 · Implement: classify (docs/code/infra), lane keys, TDD per class, tripwires None
- [ ] 3 · Verify: github-mechanics scoped to what changed
- [ ] 4 · Docs-sync + self-review: sync docs first, then `code-review` on the diff, auto-triage
- [ ] 5 · Local gate: base-fresh, then the repo'"'"'s gate, all green
- [ ] 6 · Open PR: non-draft, Conventional-Commit title, Closes, reflect on the issue
- [ ] 7 · Reviewers: copilot (on-request), claude (on-request), one bounded pass each
- [ ] 8 · CI: resolve any conflict, land None green
- [ ] 9 · Merge gate: summary, default human approval or clean opt-in (unattended: summary as PR comment, return)' \
  "$(grep '^- \[ \] ' "$f" | sed 's/ in_progress ([0-9][0-9]:[0-9][0-9]→)$//')"

# The direct calls a run made with no mechanic behind them, one line each, so
# the ones that recur across runs can be promoted to a mechanic.
check "init gives direct calls a section of their own, after the deviations log" \
  '## Deviations log

(none yet)

## Direct calls

(none yet)' \
  "$(sed -n '/^## Deviations log$/,$p' "$f")"

check "init returns the ten items for the mirror" \
  10 "$(out init 193 --scratchpad "$tmp" | jq '.items | length')"

check "a slug argument names the directory" \
  "$tmp/ship-body-rewrite/run.md" \
  "$(out init body-rewrite --scratchpad "$tmp" | jq -r '.run_file')"

check_rc "init refuses to overwrite an existing Run file" 1 "$(rc init 192 --scratchpad "$tmp")"

# --- open and close ------------------------------------------------------------

g=$(out init 200 --scratchpad "$tmp" "${done_below2[@]}" --state 2=done --state 3=skipped:fixture --state 4=done | jq -r '.run_file')
line() { grep "^- \[.\] $1 · " "$g"; }

o=$(out open 5 --file "$g"); orc=$?
check_rc "open exits ok" 0 "$orc"
check "the open line carries one half-range" \
  1 "$(line 5 | grep -c 'in_progress ([0-9][0-9]:[0-9][0-9]→)$')"
check "an open phase stays unchecked" 1 "$(line 5 | grep -c '^- \[ \] ')"
check "open tells the mirror what to set" in_progress "$(printf '%s' "$o" | jq -r '.mirror')"

# close 5 reads a passing Local gate record at the checkout's HEAD, secrets included.
printf '%s\n' '## Local gate' "- 10:00 $(git rev-parse HEAD) pass {\"secrets\":\"pass\"}" >> "$g"
c=$(out close 5 --file "$g"); crc=$?
check_rc "close exits ok" 0 "$crc"
check "close leaves one full range and no in_progress" \
  1 "$(line 5 | grep -c '^- \[x\] .*([0-9][0-9]:[0-9][0-9]→[0-9][0-9]:[0-9][0-9])$')"
check "close tells the mirror what to set" completed "$(printf '%s' "$c" | jq -r '.mirror')"

# --- refusals ------------------------------------------------------------------

out open 2 --file "$g" >/dev/null
before=$(cat "$g")
check "a second open is refused" "phase 2 is open; close it before opening 3" "$(err open 3 --file "$g")"
check_rc "a second open exits 1" 1 "$(rc open 3 --file "$g")"
check "a refused open changes nothing" "$before" "$(cat "$g")"

check "close on a phase never opened is refused, naming open" \
  'phase 7 was never opened; run `run-file open 7` first, then close it' "$(err close 7 --file "$g")"
check_rc "close on a phase that is not open exits 1" 1 "$(rc close 7 --file "$g")"

out close 2 --file "$g" >/dev/null
check "close on an already closed phase is refused" \
  "phase 2 is not open" "$(err close 2 --file "$g")"

grep -v '^- \[.\] 8 · ' "$g" > "$tmp/gapped.md"
check "a flip whose line is absent names the line and the rebuild" \
  "no phase 8 line in $tmp/gapped.md: a subagent overwrote the Run file; rebuild it with \`run-file init <issue> --rebuild [--scratchpad <dir>]\`, re-passing the --tripwires, --verifications, --reviewers, --legs and --criteria the run began with and one --state per phase the transcript accounts for (open for the one that was running, or 3 and 4 both open if they overlapped, no invented range), then log what was lost in the deviations log" \
  "$(err open 8 --file "$tmp/gapped.md")"
# A phase outside the ten is a mistyped number, not a damaged file: advice to
# rebuild would wipe an intact record.
check "a flip naming no phase of the ten is refused without the rebuild" \
  "no phase 12 line in $g" "$(err open 12 --file "$g")"
check_rc "a flip whose line is absent exits 1" 1 "$(rc open 8 --file "$tmp/gapped.md")"

check_rc "a flip on a file that is not there exits 1" 1 "$(rc open 8 --file "$tmp/nope.md")"

# --- re-open and midnight ------------------------------------------------------

out open 2 --file "$g" >/dev/null
check "re-opening appends a second half-range after the first" \
  1 "$(line 2 | grep -c '([0-9][0-9]:[0-9][0-9]→[0-9][0-9]:[0-9][0-9]) in_progress ([0-9][0-9]:[0-9][0-9]→)$')"
out close 2 --file "$g" >/dev/null
check "closing again leaves two ranges" \
  1 "$(line 2 | grep -c '^- \[x\] .*([0-9][0-9]:[0-9][0-9]→[0-9][0-9]:[0-9][0-9]) ([0-9][0-9]:[0-9][0-9]→[0-9][0-9]:[0-9][0-9])$')"

# A phase opened at 23:58 and closed after midnight: the close is stamped +1d
# rather than reading as a range that runs backwards. The clock the mechanic
# reads is stubbed on PATH, so the case proves the same thing at every hour of
# the day rather than only while the real clock sits before the open stamp.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/date" <<'STUB'
#!/usr/bin/env bash
[ "$1 $2" = "-u +%H:%M" ] && { echo 00:02; exit 0; }
exec /usr/bin/env -i PATH=/usr/bin:/bin date "$@"
STUB
chmod +x "$tmp/bin/date"
sed 's|^- \[.\] 1 · \(.*\)|- [ ] 1 · \1 in_progress (23:58→)|' "$g" > "$tmp/midnight.md"
( PATH="$tmp/bin:$PATH"; out close 1 --file "$tmp/midnight.md" >/dev/null )
check "a close earlier than its open is stamped +1d" \
  1 "$(grep -c '^- \[x\] 1 · .*(23:58→00:02+1d)$' "$tmp/midnight.md")"

# --- skip ----------------------------------------------------------------------

s=$(out skip 3 "small lane" --file "$g"); src=$?
check_rc "skip exits ok" 0 "$src"
check "skip marks the phase completed with its reason" \
  1 "$(line 3 | grep -c '^- \[x\] 3 · .* skipped (small lane)$')"
check "skip tells the mirror what to set" completed "$(printf '%s' "$s" | jq -r '.mirror')"
check_rc "skip refuses an open phase" 1 "$(out open 4 --file "$g" >/dev/null; rc skip 4 "small lane" --file "$g")"
check_rc "skip needs a reason" 2 "$(rc skip 3 --file "$g")"

# A refusal is on stderr as well as in the JSON on stdout: `| jq -r .mirror` over
# the stdout alone reads a refusal as `null` and exit 0 (ship #407).
sout=$(bash "$m" skip 4 "small lane" --file "$g" 2>"$tmp/skip.err"); src=$?
check "an open phase's refusal is in the JSON error on stdout" \
  "phase 4 is open; close it before skipping it" "$(jq -r .error <<<"$sout")"
check "the same refusal is on stderr" \
  "phase 4 is open; close it before skipping it" "$(cat "$tmp/skip.err")"
check_rc "the refusal exits 1" 1 "$src"

# A grep that fails (exit 2, as against 1 for no match) is a failed read, never a
# clean answer: each guard and the phase lookup answer tooling, not a pass and
# not "a subagent overwrote the Run file".
gshim=$tmp/gshim; mkdir -p "$gshim"
shimgrep() { # shimgrep <text>: a grep that exits 2 on a call whose arguments contain <text>
  printf '#!/bin/sh\ncase "$*" in *"%s"*) exit 2 ;; esac\nexec %s "$@"\n' "$1" "$(command -v grep)" > "$gshim/grep"
  chmod +x "$gshim/grep"
}
gerr() { PATH=$gshim:$PATH bash "$m" "$@" 2>/dev/null | jq -r '.error'; }
grc()  { PATH=$gshim:$PATH bash "$m" "$@" >/dev/null 2>&1; echo $?; }
shimgrep '→'
check_rc "a failing grep in the --tripwires guard is tooling" 2 "$(grc init 310 --scratchpad "$tmp" --tripwires 'x in_progress (10:00→)')"
check "and says which guard could not read" "cannot check --tripwires for the Run file's own state shapes: grep failed" \
  "$(gerr init 311 --scratchpad "$tmp" --tripwires 'x')"
check "and the guard wrote no Run file" "" "$(ls "$tmp/ship-310/run.md" 2>/dev/null)"
sk=$(out init 312 --scratchpad "$tmp" | jq -r '.run_file'); held=$(cat "$sk")
check_rc "a failing grep in the skip reason guard is tooling" 2 "$(grc skip 3 'r (10:00→)' --file "$sk")"
check "and says which guard could not read" "cannot check that reason for the Run file's own state shapes: grep failed" \
  "$(gerr skip 3 'r' --file "$sk")"
check "and the Run file is as it was" "$held" "$(cat "$sk")"
shimgrep ' · '
check_rc "a failing grep reading a phase line is tooling, not a clobbered Run file" 2 "$(grc open 3 --file "$sk")"
check "and says the read failed" "cannot read the phase lines in $sk: grep failed" "$(gerr open 3 --file "$sk")"
rm "$gshim/grep"


# --- timing --------------------------------------------------------------------

# A complete run, stamped by hand so the arithmetic has a known answer.
t=$(out init 300 --scratchpad "$tmp" | jq -r '.run_file')
stamps() { # stamps <file> <phase>=<tail> ...
  local f=$1; shift
  local pair n tail
  for pair in "$@"; do
    n=${pair%%=*}; tail=${pair#*=}
    tail=$tail n=$n awk '
      $0 ~ "^- \\[.\\] " ENVIRON["n"] " · " {
        sub(/^- \[.\] /, ""); sub(/ in_progress \([0-9][0-9]:[0-9][0-9]→\)$/, "")
        while (sub(/ \([0-9][0-9]:[0-9][0-9]→[0-9][0-9]:[0-9][0-9](\+1d)?\)/, "")) { }
        print "- [x] " $0 " " ENVIRON["tail"]; next
      } { print }' "$f" > "$f.s" && mv "$f.s" "$f"
  done
}
stamps "$t" '0=(10:00→10:05)' '1=(10:05→10:15)' '2=(10:15→10:45)' '4=(10:45→11:00)' \
            '5=(11:00→11:10)' '6=(11:10→11:20)' '7=(11:20→11:50)' '8=(11:50→12:00)'
out skip 3 "small lane" --file "$t" >/dev/null

tj=$(out timing --file "$t")
check "start→PR is phase 0's open to phase 6's close" 80 "$(printf '%s' "$tj" | jq -r '.start_to_pr')"
check "PR→gate is phase 6's close to phase 8's close" 40 "$(printf '%s' "$tj" | jq -r '.pr_to_gate')"
check "a per-phase field is its own range" 30 "$(printf '%s' "$tj" | jq -r '.phases["2"]')"
check "a skipped phase reads skipped, not unverified" skipped "$(printf '%s' "$tj" | jq -r '.phases["3"]')"
check "the row is the merge summary's line" \
  'start→PR 80m · PR→gate 40m · per phase: 0 5 · 1 10 · 2 30 · 3 skipped · 4 15 · 5 10 · 6 10 · 7 30 · 8 10 · last CI wait during review unverified' \
  "$(printf '%s' "$tj" | jq -r '.row')"
check_rc "timing exits ok" 0 "$(rc timing --file "$t")"

# Phase 8 opens once phase 7 closes, so its range is the wait left after review;
# the saved ci-wait answer's minutes inside phase 7 are the overlap (#1655).
ci_saved() { # ci_saved <settled_at> <waited_s>
  printf '{"status":"green","settled_at":"%s","waited_s":%s}\n' "$1" "$2" > "$(dirname "$t")/ci-wait.json"
}
split() { out timing --file "$t" | jq -r '"\(.phases["7"]) \(.phases["8"]) \(.ci_overlap)"'; }
stamps "$t" '7=(11:20→11:50)' '8=(11:50→11:50)'
ci_saved 2026-12-22T11:40:00Z 1200
check "CI that settles before the review leaves phase 8 nothing and is all overlap" '30 0 20' "$(split)"
check "and the row carries it" '8 0 · last CI wait during review 20m' \
  "$(out timing --file "$t" | jq -r '.row | split(" · ")[-2:] | join(" · ")')"
stamps "$t" '8=(11:50→12:05)'
ci_saved 2026-12-22T12:05:00Z 1500
check "CI restarted by a push in review splits at phase 7's close" '30 15 10' "$(split)"
ci_saved 2026-12-22T12:04:00Z 600
check "CI that starts after the review overlaps nothing" '30 15 0' "$(split)"
ci_saved 2026-12-22T12:05:00Z 900
check "nor does CI that starts as phase 7 closes" 0 "$(out timing --file "$t" | jq -r .ci_overlap)"
ci_saved 2026-12-22T11:20:00Z 600
check "nor CI that settles as phase 7 opens" 0 "$(out timing --file "$t" | jq -r .ci_overlap)"
ci_saved 2026-12-22T11:30:00Z 0
check "a wait that found CI settled is no minutes" 0 "$(out timing --file "$t" | jq -r .ci_overlap)"
stamps "$t" '7=(11:20→11:30) (11:40→11:50)'
ci_saved 2026-12-22T11:45:00Z 1200
check "a re-opened phase 7 counts each range" 10 "$(out timing --file "$t" | jq -r .ci_overlap)"
stamps "$t" '7=(23:50→00:20+1d)'
ci_saved 2026-12-23T00:10:00Z 900
check "a wait across midnight UTC lies in the range that crossed it" 15 "$(out timing --file "$t" | jq -r .ci_overlap)"
ci_saved 2026-12-22T23:58:00Z 300
check "and so does one that settled before midnight" 5 "$(out timing --file "$t" | jq -r .ci_overlap)"
printf '{"status":"green","waited_s":60}\n' > "$(dirname "$t")/ci-wait.json"
check "a saved answer with no settled_at is unverified" unverified "$(out timing --file "$t" | jq -r .ci_overlap)"
rm "$(dirname "$t")/ci-wait.json"
u=$(out init 355 --scratchpad "$tmp" | jq -r '.run_file')
out skip 7 "no reviewers" --file "$u" >/dev/null
check "a skipped phase 7 has no overlap to report" skipped "$(out timing --file "$u" | jq -r .ci_overlap)"

# A re-opened phase sums its ranges, and a range stamped +1d crossed midnight.
stamps "$t" '2=(10:15→10:45) (11:00→11:05)' '1=(23:58→00:12+1d)'
tj=$(out timing --file "$t")
check "a re-opened phase sums its ranges" 35 "$(printf '%s' "$tj" | jq -r '.phases["2"]')"
check "a +1d close crossed midnight" 14 "$(printf '%s' "$tj" | jq -r '.phases["1"]')"

# A rebuilt file: the ranges the rebuild could not recover are absent, so the
# aggregate that needs one of them has no endpoint.
r=$(out init 301 --scratchpad "$tmp" | jq -r '.run_file')
stamps "$r" '0=(09:00→09:10)' '6=' '8=(10:00→10:30)'
rj=$(out timing --file "$r")
check "an aggregate missing an endpoint is unverified" \
  unverified "$(printf '%s' "$rj" | jq -r '.start_to_pr')"
check "so is the aggregate on the other side of it" \
  unverified "$(printf '%s' "$rj" | jq -r '.pr_to_gate')"
check "a phase closed with no range is unverified" \
  unverified "$(printf '%s' "$rj" | jq -r '.phases["6"]')"
check "a phase that does carry a range is still a number" \
  10 "$(printf '%s' "$rj" | jq -r '.phases["0"]')"



finish
