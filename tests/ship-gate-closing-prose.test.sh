#!/usr/bin/env bash
# Ship's merge-gate closing sequence and its stop table are prose a run follows
# without a mechanic behind them (#1211), so each is pinned by the clause that
# states it, read from one line so a wrapped clause still matches. Each clause
# is also run against the same sentence with its meaning negated, which the
# matcher must reject.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

flat() { tr '\n' ' ' | tr -s ' '; }
has() { grep -qiF -- "$2" <<<"$1" && echo yes || echo no; }
gate=$(flat < skills/ship-run/reference/merge-gate.md)
skill=$(flat < skills/ship-run/SKILL.md)
isolate=$(flat < skills/ship-run/reference/isolate.md)

# <case>¦<text read>¦<clause it must hold>¦<the clause with its meaning negated>
rules=(
  "the merge gate leaves the worktree before cleanup removes it¦gate¦then \`ExitWorktree\` with \`action: \"keep\"\` (skip it if [adopted](isolate.md#adopting-the-launched-worktree); \`cleanup\` owns the removal), and last \`cleanup <issue>\`, or \`cleanup none <head_ref>\`¦then \`cleanup <issue>\`, or \`cleanup none <head_ref>\`, and last \`ExitWorktree\` with \`action: \"keep\"\` (skip it if [adopted](isolate.md#adopting-the-launched-worktree); \`cleanup\` owns the removal)"
  "the stop table reports any preflight reason verbatim, with no claim¦skill¦each reason, verbatim (\`host-unreachable\` for a failed read) | no claim |¦each reason, verbatim (\`host-unreachable\` for a failed read) | claim held |"
  "a branch ending in the issue number is existing branch¦isolate¦a head branch on origin ending in \`-<issue>\` is \`existing branch\`¦a head branch on origin ending in \`-<issue>\` is \`existing PR\`"
)
for r in "${rules[@]}"; do
  IFS='¦' read -r name where clause negated <<<"$r"
  case $where in gate) text=$gate ;; skill) text=$skill ;; isolate) text=$isolate ;; esac
  check "$name" yes "$(has "$text" "$clause")"
  check "$name: the negated clause is refused" no "$(has "$negated" "$clause")"
done
finish
