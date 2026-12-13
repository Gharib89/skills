#!/usr/bin/env bash
# #1633: `run-file retract` withdraws a run's own mistaken `note Criteria` entry or
# `ran` line on the record, instead of the run recording it as met or editing the
# file by hand. A retracted criterion needs no `Criterion <n>:` line and never
# counts as unmet; a retracted `Ran:` line no longer gives `close 3` its head.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/run-file-lib.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
bin=$tmp/bin repo=$tmp/repo
mkdir -p "$bin" "$repo/docs/agents"
cp -r skills/ship-run/scripts/run-file.sh skills/ship-run/scripts/_lib.sh skills/ship-run/scripts/lib "$bin/"
git init -q "$repo"
cat > "$bin/read-pr.sh" <<STUB
#!/usr/bin/env bash
printf '{"head_sha":"%s"}\n' "\$(cat "$tmp/pr-head")"
STUB
chmod +x "$bin/read-pr.sh"
cat > "$repo/docs/agents/ship.md" <<'PROFILE'
## PR
Merge: on-clean-gate

## CI
Legs:
  test: prove the change

## Reviewers
### primary
Trigger: on-request
Fallback-for: None.
PROFILE
head=$(run_file_commit_profile "$repo" "$tmp/origin.git") || exit 2
printf '%s\n' "$head" > "$tmp/pr-head"
cat > "$tmp/ci.json" <<CI
{"status":"green","head_sha":"$head","checks":[{"name":"test","status":"success"}],"legs":["test"],"missing_legs":[],"failing":[],"non_leg_failing":[],"unlisted":[],"waited_s":0}
CI

n=0 rf=""
call() { out=$(cd "$repo" && bash "$bin/run-file.sh" "$@" 2>"$tmp/err"); status=$?; err=$(cat "$tmp/err"); }
has() { case $2 in *"$1"*) echo yes ;; *) echo no ;; esac; }
# A Run file with phase 5 open, one issue criterion and the evidence close 5 reads.
fresh() {
  n=$((n + 1))
  rf=$(printf '%s\n' '- [ ] the issue criterion' \
    | bash "$bin/run-file.sh" init "c$n" --scratchpad "$tmp/sp" --criteria - --verifications X \
        --state 0=done --state 1=done --state 2=done --state 3=done --state 4=done --state 5=open | jq -r .run_file)
  printf '%s\n' 'Round: self-review 1: no findings' 'Stop: self-review: tree unchanged' '## Local gate' "- 10:00 $head pass {\"secrets\":\"pass\"}" >> "$rf"
  printf '%s\n' 'Round: primary 1: clean' "Stop: primary: tree unchanged at $head" >> "$rf"
  cp "$tmp/ci.json" "$(dirname "$rf")/ci-wait.json"
}
refused() { # refused <case> <fragment>: exit 1, the reason on stderr, the record as it was
  check_rc "$1: exits 1" 1 "$status"
  check "$1: names it" yes "$(has "$2" "$err")"
  check "$1: leaves the record as it was" "$held" "$(cat "$rf")"
}

# --- a criterion a note added ----------------------------------------------------

fresh
call note Criteria 'a mistaken line' --file "$rf"
echo 'Criterion 1: met: ok' >> "$rf"
held=$(cat "$rf"); call close 5 --file "$rf"
check_rc "control: the stray criterion holds close 5 with no line" 1 "$status"

call retract criterion 2 'a stray note, not a criterion' --file "$rf"
check_rc "retracting the note's criterion exits 0" 0 "$status"
check "and prints one JSON line" "{\"run_file\":\"$rf\",\"retracted\":\"criterion\",\"criterion\":2,\"reason\":\"a stray note, not a criterion\"}" "$(jq -c . <<<"$out")"
check "the entry and the reason stay readable in the Run file" 2 \
  "$(grep -cF -e '- 2: a mistaken line' -e 'a stray note, not a criterion' "$rf")"
call close 5 --file "$rf"
check_rc "close 5 then passes with no Criterion line for it" 0 "$status"

fresh; call note Criteria 'a mistaken line' --file "$rf"; call retract criterion 2 'stray' --file "$rf"
echo 'Criterion 1: met: ok' >> "$rf"
call gate summary 7 --file "$rf"
check "gate summary leaves it out of unmet_criteria" '[]' "$(jq -c .unmet_criteria <<<"$out")"
check "and gate clean does not hold on it" true "$(jq -r '.clean' <<<"$out")"
echo 'Criterion 2: not met: written before the retraction was noticed' >> "$rf"
call gate summary 7 --file "$rf"
check "a stale not met line for a retracted criterion never counts" '[]' "$(jq -c .unmet_criteria <<<"$out")"

# --- refusals ---------------------------------------------------------------------

fresh; call note Criteria 'a mistaken line' --file "$rf"; held=$(cat "$rf")
call retract criterion 1 'wrong' --file "$rf"
refused "a criterion init wrote from the issue" 'issue'
call retract criterion 9 'wrong' --file "$rf"
refused "a criterion that does not exist" 'no criterion 9'
call retract criterion 2 'first' --file "$rf"; held=$(cat "$rf")
call retract criterion 2 'again' --file "$rf"
refused "a criterion already retracted" 'already retracted'
call retract criterion 2 '' --file "$rf"
check_rc "an empty reason is malformed" 2 "$status"
check "and leaves the record as it was" "$held" "$(cat "$rf")"

# --- a ran line -------------------------------------------------------------------

fresh
g() { git -C "$repo" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
first=$(g rev-parse HEAD)
call ran X --file "$rf"
g commit -q --allow-empty -m two
second=$(g rev-parse HEAD)
call ran X --file "$rf"
held=$(cat "$rf")
call retract ran X 'run for the wrong verification' --file "$rf"
check_rc "retracting the later ran exits 0" 0 "$status"
check "and prints one JSON line" "{\"run_file\":\"$rf\",\"retracted\":\"ran\",\"name\":\"X\",\"head\":\"$second\",\"reason\":\"run for the wrong verification\"}" "$(jq -c . <<<"$out")"
check "the retracted line and its reason stay readable" 1 "$(grep -c 'run for the wrong verification' "$rf")"
call close 3 --file "$rf" --result X=pass
check "close 3 records the earlier head" "- X: pass at $first" "$(grep '^- X: ' "$rf")"

fresh; call ran X --file "$rf"; held=$(cat "$rf")
call retract ran X 'once' --file "$rf"; held=$(cat "$rf")
call retract ran X 'twice' --file "$rf"
refused "a ran already retracted, no other left" 'no Ran line'
call retract ran Y 'never ran' --file "$rf"
refused "a ran for a name that never ran" 'no Ran line'
fresh; call ran X --file "$rf"; call retract ran X 'once' --file "$rf"
call close 3 --file "$rf" --result X=pass
check "with every ran retracted, close 3 stamps the checkout's HEAD" "- X: pass at $(g rev-parse HEAD)" "$(grep '^- X: ' "$rf")"

# --- near-miss input ---------------------------------------------------------------

# close 3 and retract read one line (ran_line): a later fenced or malformed `Ran:`
# line is the one both take, so the retraction always changes what close 3 reads.
fresh; printf '%s\n' "Ran: X at $head" '```' "Ran: X at not-a-sha" '```' >> "$rf"; held=$(cat "$rf")
call retract ran X 'last line is no sha' --file "$rf"
refused "the last Ran line is no sha" 'no Ran line'
fresh; printf '%s\n' "Ran: X at $head" '```' "Ran: X at $first" '```' >> "$rf"
call retract ran X 'the line close 3 reads' --file "$rf"
check "retract renames the line close 3 would read" "Ran-retracted: X at $first: the line close 3 reads" "$(grep 'Ran-retracted' "$rf")"
check "--help documents retract's answer" 1 "$(bash skills/ship-run/scripts/run-file.sh --help 2>&1 | grep -c 'retract: {run_file, retracted')"
# close 3 stamps HEAD when the last Ran line ends in no sha (ran_sha is empty).
fresh; printf '%s\n' "Ran: X at $head" "Ran: X at not-a-sha" >> "$rf"
call close 3 --file "$rf" --result X=pass
check "close 3 falls back to HEAD on a Ran line with no sha" "- X: pass at $(g rev-parse HEAD)" "$(grep '^- X: ' "$rf")"
# A `- ` prefixed line is read as the gates read it, and keeps its prefix.
fresh; printf '%s\n' "- Ran: X at $head" >> "$rf"
call retract ran X 'prefixed' --file "$rf"
check_rc "a dash-prefixed Ran line is retracted" 0 "$status"
check "and keeps its prefix" "- Ran-retracted: X at $head: prefixed" "$(grep 'Ran-retracted' "$rf")"
# A verification name may begin with `--` (run-file-record.test.sh): retract takes it too.
fresh; printf '%s\n' "Ran: --dashed at $head" >> "$rf"
call retract ran --dashed 'wrong run' --file "$rf"
check_rc "a name that begins with -- is retracted" 0 "$status"
check "and its line is renamed" "Ran-retracted: --dashed at $head: wrong run" "$(grep 'Ran-retracted' "$rf")"
# A line whose tail is no sha, and another verification's line, are no target.
fresh; printf '%s\n' 'Ran: X at not-a-sha' >> "$rf"; held=$(cat "$rf")
call retract ran X 'near miss' --file "$rf"
refused "a Ran line with no sha" 'no Ran line'
fresh; printf '%s\n' "Ran: XY at $head" >> "$rf"; held=$(cat "$rf")
call retract ran X 'near miss' --file "$rf"
refused "a name that only begins with X" 'no Ran line'
# A fenced Retracted line retracts nothing.
fresh; call note Criteria 'a mistaken line' --file "$rf"; printf '%s\n' '```' '## Criteria' 'Retracted: 2: decoy' '```' >> "$rf"
call retract criterion 2 'real' --file "$rf"
check_rc "a fenced Retracted decoy does not make it already retracted" 0 "$status"
check "and the real line is appended" 1 "$(grep -c '^Retracted: 2: real$' "$rf")"

finish
