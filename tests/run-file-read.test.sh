#!/usr/bin/env bash
# The run-file mechanic's `read` field: every flip that opens a phase (init's own
# open of phase 0, `open` and `next`) names the reference a run re-reads for that
# phase after a context summary; the file exists in the skill, and it is the file
# SKILL.md's own step for that phase cites, so the map in lib/run-file-items.sh
# cannot drift from the pipeline it points back into (#1486).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

m=skills/ship-run/scripts/run-file.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
out() { bash "$m" "$@" 2>/dev/null; }

# cited <n> <read>: <read> is non-empty, exists, and phase <n>'s step links it.
cited() {
  local step
  step=$(awk -v h="**$1 · " 'index($0, h) == 1 { on = 1 } on && /^$/ { exit } on' skills/ship-run/SKILL.md)
  [ -n "$2" ] && [ "$2" != null ] && [ -f "skills/ship-run/$2" ] && [ -n "$step" ] \
    && grep -qF "]($2" <<<"$step" && echo true || echo false
}

r=$(out init zero --scratchpad "$tmp" | jq -r .read)
check "init's open of phase 0 names the file its step cites ($r)" true "$(cited 0 "$r")"

# Each later phase opened by `open`, over a record whose earlier phases are done.
states=(--state "0=done")
for p in 1 2 3 4 5 6 7 8 9; do
  f=$(out init "open-$p" --scratchpad "$tmp" "${states[@]}" | jq -r .run_file)
  r=$(out open "$p" --file "$f" | jq -r .read)
  check "open $p names the file its step cites ($r)" true "$(cited "$p" "$r")"
  states+=(--state "$p=done")
done

# Each phase opened by `next`, over a record with nothing open (`next` then opens alone).
states=()
for p in 1 2 3 4 5 6 7 8 9; do
  f=$(out init "next-$p" --scratchpad "$tmp" "${states[@]}" --state "$((p - 1))=skipped:fixture" | jq -r .run_file)
  r=$(out next "$p" --file "$f" | jq -r .opened.read)
  check "next $p names the file its step cites ($r)" true "$(cited "$p" "$r")"
  states+=(--state "$((p - 1))=done")
done
finish
