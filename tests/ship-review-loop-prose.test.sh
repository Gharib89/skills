#!/usr/bin/env bash
# Ship's review loop and turn discipline are prose a run follows without a
# mechanic behind them (#938), so each rule is pinned by the clause that states
# it, read from one line so a wrapped clause still matches. Each clause is also
# run against the same sentence with its meaning negated, which the matcher must
# reject.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

flat() { tr '\n' ' ' | tr -s ' '; }
has() { grep -qiF -- "$2" <<<"$1" && echo yes || echo no; }
loop=$(awk '/^## A window that closes with no round/{f=1; next} /^## /{f=0} f' skills/ship-run/reference/review-unconverged.md | flat)
skill=$(flat < skills/ship-run/SKILL.md)
round=$(awk '/^## The round/{f=1; next} /^## /{f=0} f' skills/ship-run/reference/review-loop.md | flat)
waits=$(awk '/^## Waits past 540 s/{f=1; next} /^## /{f=0} f' skills/ship-run/reference/mechanics.md | flat)
reading=$(awk '/^## Reading a round/{f=1; next} /^## /{f=0} f' skills/ship-run/reference/review-loop.md | flat)
triage=$(awk '/^## Triage, fix, reply/{f=1; next} /^## /{f=0} f' skills/ship-run/reference/review-loop.md | flat)

check 'review-unconverged has the closed-window section' yes "$([ -n "$loop" ] && echo yes || echo no)"

# <case>|<text read>|<clause it must hold>|<the clause with its meaning negated>
rules=(
  "a closed window with not_reviewed set is the round's answer|loop|A window that closes with \`done: false\` and \`not_reviewed\` set is that round's answer|A window that closes with \`done: false\` and \`not_reviewed\` set is not that round's answer"
  "no second window opens for the same round|loop|no second window opens for the same round|a second window opens for the same round"
  "a pending answer is no closed window|waits|A pending answer is not a closed window|A pending answer is a closed window"
  "the stale-head re-poll needs no landed round|loop|bar \`unreachable\` with \`landed_by\` null on a \`head_sha\`|bar \`unreachable\` on a \`head_sha\`"
  "a round after a tree-changing fix stops not landed|loop|\`Stop: <reviewer>: not landed\`|\`Stop: <reviewer>: tree unchanged\`"
  "the stop is final|loop|that exit is final|that exit is not final"
  "the fallback that names it is driven per Fallbacks|loop|reviewer that names it, if any, is driven per [Fallbacks](#fallbacks)|reviewer that names it, if any, is not driven per [Fallbacks](#fallbacks)"
  "the round points at the section|round|A window that closes with no round|A window that closes with a round"
  "a turn never ends on a plan line|skill|A turn never ends on a plan line|A turn may end on a plan line"
  "a background job's end is announced in one line|skill|announce its end in one line|announce its end in a paragraph"
  "the body is re-read after each push|triage|Re-read the body after each push|Re-read the body at the loop's exit"
  "the re-read diffs from the last body write|triage|\`git diff <head at the last body write>..HEAD\`|\`git diff <head the round read>..HEAD\`"
  "an outline the diff's calls, order or guards outgrew rewrites the body|triage|when the outline no longer shows the diff's calls, order or guards|when the outline still shows the diff's calls, order or guards"
  "an unnamed removal, default move or consolidation rewrites it|triage|the push removed a sentence, moved a default or consolidated code the body does not name|the push removed a sentence, moved a default or consolidated code the body names"
  "a round's poll does not wait for CI|round|\`poll-pr <pr> --reviewer <name> [--since <iso>] --brief --ci-pending-ok\`|\`poll-pr <pr> --reviewer <name> [--since <iso>] --brief\`"
  "the host's head is read through poll-pr --sha|reading|\`poll-pr <pr> --reviewer <name> --brief --ci-pending-ok --full <ids> --sha <head_sha>\`|\`poll-pr <pr> --reviewer <name> --brief --ci-pending-ok --full <ids>\`"
  "a host head other than local HEAD takes --sha before the poll|reading|is not local HEAD), pass it as \`--sha\` before polling|is not local HEAD), pass it as \`--sha\` once the window closes"
  "never a direct read of a round or thread|reading|Never read a round's body or a thread with a direct call|Read a round's body or a thread with a direct call"
)
for r in "${rules[@]}"; do
  IFS='|' read -r name where clause negated <<<"$r"
  case $where in loop) text=$loop ;; skill) text=$skill ;; round) text=$round ;; waits) text=$waits ;; reading) text=$reading ;; triage) text=$triage ;; esac
  check "$name" yes "$(has "$text" "$clause")"
  check "$name: the negated clause is refused" no "$(has "$negated" "$clause")"
done
finish
