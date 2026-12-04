#!/usr/bin/env bash
# Phase 9 names the relative merge.sh invocation: auto mode admits the relative
# path an allow rule can match and refuses the absolute base-directory one, so
# the prose must name the form before a run writes the call. The prose names the
# project skill folder by role (the runtime map holds its path), so the predicate
# anchors on that role.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

dir='.claude/skills/ship-run/scripts'
rel="$dir/merge.sh"
flat() { tr '\n' ' ' | tr -s ' '; }
step=$(awk '/^## Attended: post, then wait/{f=1;next} /^## /{f=0} f' skills/ship-run/reference/merge-gate.md | flat)
setup=$(flat < skills/setup-skills/SKILL.md)
# Each predicate anchors on the sentence's opening words, so a negated sentence
# fails it on the negation, not on letter case.
names_relative() { grep -qF "Run each of \`run-file.sh gate admit\` and \`merge.sh\` bare, as its own shell call from the worktree root: the project skill folder's \`ship-run/scripts/...\`" <<<"$1"; }
confines_absolute() { grep -qF '(the absolute base-directory path for an install with no project copy)' <<<"$1"; }
names_allow_rule() { grep -qF "so tell them to add \`Bash($rel:*)\` and \`Bash($dir/run-file.sh gate admit:*)\` under \`permissions.allow\`" <<<"$1"; }
yn() { "$@" && echo yes || echo no; }

check "phase 9 merge step names the relative merge.sh" yes "$(yn names_relative "$step")"
check "phase 9 merge step confines the absolute form to an install with no project copy" yes \
  "$(yn confines_absolute "$step")"
check "setup-skills tells a consumer to allow the relative merge.sh and gate admit" yes "$(yn names_allow_rule "$setup")"

# Negated fixtures: the same assertions fail on the sentences with their meaning reversed.
check "negated: never invoke the relative path" no \
  "$(yn names_relative "Never run each of \`run-file.sh gate admit\` and \`merge.sh\` bare, as its own shell call from the worktree root: the project skill folder's \`ship-run/scripts/...\`")"
check "negated: absolute form for every install" no \
  "$(yn confines_absolute '(the absolute base-directory path for every install)')"
check "negated: do not add the allow rule" no \
  "$(yn names_allow_rule "so do not add \`Bash($rel:*)\` and \`Bash($dir/run-file.sh gate admit:*)\` under \`permissions.allow\`")"
finish
