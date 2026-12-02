#!/usr/bin/env bash
# The run-file mechanic's `read` field: every flip that opens a phase, through
# `open` and through `next`, names the reference file a run re-reads for that
# phase after a context summary, and that file exists in the skill (#1486).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

m=skills/ship-run/scripts/run-file.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
out() { bash "$m" "$@" 2>/dev/null; }

# Phase 0 is opened by `init` itself.
r=$(out init zero --scratchpad "$tmp" | jq -r .read)
check "init's open of phase 0 names a file that exists ($r)" true "$([ -n "$r" ] && [ -f "skills/ship-run/$r" ] && echo true || echo false)"

# Each later phase opened by `open`, over a record whose earlier phases are done.
states=(--state "0=done")
for p in 1 2 3 4 5 6 7 8 9; do
  f=$(out init "open-$p" --scratchpad "$tmp" "${states[@]}" | jq -r .run_file)
  r=$(out open "$p" --file "$f" | jq -r .read)
  check "open $p names a reference" true "$([ -n "$r" ] && [ "$r" != null ] && echo true || echo false)"
  check "open $p names a file that exists ($r)" true "$([ -f "skills/ship-run/$r" ] && echo true || echo false)"
  states+=(--state "$p=done")
done

# Each phase opened by `next`, over a record with nothing open (`next` then opens alone).
states=()
for p in 1 2 3 4 5 6 7 8 9; do
  f=$(out init "next-$p" --scratchpad "$tmp" "${states[@]}" --state "$((p - 1))=skipped:fixture" | jq -r .run_file)
  r=$(out next "$p" --file "$f" | jq -r .opened.read)
  check "next $p names a file that exists ($r)" true "$([ -n "$r" ] && [ -f "skills/ship-run/$r" ] && echo true || echo false)"
  states+=(--state "$((p - 1))=done")
done
finish
