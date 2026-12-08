#!/usr/bin/env bash
# skills/ship-run/scripts/run-file.sh `suite`: an audit run's local suite (the
# full rung, an e2e leg CI skips) tells a flaky start from a real break. A
# failing suite runs once more, the failed run having warmed what it needed; a
# pass then is `flaky`, a second failure `break`. The seam is `run-file suite
# <name> --file <run file> -- <command>...`: an exit code, one JSON answer, and
# the `Suite:` line under `## Verification`. Driven end to end over a copy of
# the mechanic in a fixture checkout.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
bin=$T/bin repo=$T/repo
mkdir -p "$bin"
cp -r skills/ship-run/scripts/run-file.sh skills/ship-run/scripts/_lib.sh skills/ship-run/scripts/lib "$bin/"

git init -q -b main "$repo"
g() { git -C "$repo" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
mkdir "$repo/sub"
printf 'ok\n' > "$repo/marker.txt"
g add -A && g commit -qm base
head=$(g rev-parse HEAD)

rf=$(cd "$repo" && bash "$bin/run-file.sh" init audit-pr-7 --scratchpad "$T/sp" --state 5=open | jq -r .run_file)
# suite <cwd> <args>...: sets out and status for one call.
suite() { local d=$1; shift; out=$(cd "$d" && bash "$bin/run-file.sh" suite "$@" 2>/dev/null); status=$?; }
# A command failing its first <n> runs, counted in a file outside the checkout.
flaky_cmd() { printf 'c=$(cat %s 2>/dev/null || echo 0); c=$((c+1)); echo $c > %s; echo run $c; [ $c -gt %s ]' "$T/count" "$T/count" "$1"; }

# --- a pass runs once ----------------------------------------------------------------

rm -f "$T/count"
suite "$repo/sub" e2e --file "$rf" -- sh -c "$(flaky_cmd 0); cat marker.txt"
check_rc "a passing suite exits 0" 0 "$status"
check "it ran once, at the checkout top" "1 ok" "$(cat "$T/count") $(jq -r .last <<<"$out")"
check "the answer names the suite, its result, each exit and the head" \
  "{\"name\":\"e2e\",\"result\":\"pass\",\"exits\":[0],\"head\":\"$head\"}" \
  "$(jq -c '{name, result, exits, head}' <<<"$out")"
check "the line lands under ## Verification" \
  "## Verification

Suite: e2e: pass at $head" \
  "$(sed -n '/^## Verification$/,$p' "$rf")"

# --- a failure that passes on its one re-run is flaky -------------------------------

rm -f "$T/count"
suite "$repo" e2e --file "$rf" -- sh -c "$(flaky_cmd 1)"
check_rc "a suite passing on its re-run exits 0" 0 "$status"
check "it ran twice" 2 "$(cat "$T/count")"
check "flaky, with both exits" '"flaky" [1,0]' "$(jq -c .result <<<"$out") $(jq -c .exits <<<"$out")"
check "the flaky line names the first run's exit and last line" \
  "Suite: e2e: flaky at $head: exit 1 then 0: run 1" "$(tail -n 1 "$rf")"

# --- two failures are a break ------------------------------------------------------

rm -f "$T/count"
suite "$repo" 'full rung' --file "$rf" -- sh -c "$(flaky_cmd 2); exit 4"
check_rc "a suite failing its re-run exits 1" 1 "$status"
check "it ran twice, never a third time" 2 "$(cat "$T/count")"
check "break, with both exits" '"break" [4,4]' "$(jq -c .result <<<"$out") $(jq -c .exits <<<"$out")"
check "the break line names both exits and the re-run's last line" \
  "Suite: full rung: break at $head: exit 4 then 4: run 2" "$(tail -n 1 "$rf")"

# --- refusals write nothing -------------------------------------------------------

before=$(cat "$rf")
suite "$repo" 'e2e: web' --file "$rf" -- true
check_rc "a name holding ': ' is refused" 2 "$status"
suite "$repo" e2e --file "$rf" -- ''
check_rc "an empty command is refused" 2 "$status"
suite "$repo" e2e --file "$rf"
check_rc "no command is refused" 2 "$status"
suite "$repo" --issue --file "$rf" -- true
check_rc "a flag as the name is refused" 2 "$status"
(cd "$repo" && bash "$bin/run-file.sh" note Verification "Suite: e2e: pass at $head" --file "$rf" >/dev/null 2>&1)
check_rc "note refuses a Suite line, which only suite writes" 1 "$?"
check "no refusal wrote to the Run file" "$before" "$(cat "$rf")"

finish
