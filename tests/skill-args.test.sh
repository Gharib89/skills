#!/usr/bin/env bash
# Claude Code replaces `$0` to `$9` in a SKILL.md with words of the arguments
# the skill was started with, so a shell positional written bare there reaches
# the session as an argument word. `${1}` is left alone (measured, 2.1.355).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

# shellcheck disable=SC2016  # a literal dollar sign
check "no SKILL.md this repo writes carries a bare dollar-digit" "" "$(grep -nE '\$[0-9]' skills/*/SKILL.md)"

# The three commands still run as written, extracted from SKILL.md.
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
skill=$PWD/skills/update-skills/SKILL.md
cmd() { grep -E "^ *bash -c .*$1" "$skill" | sed "s/^ *//; s|'<term>'|OLD.md|; s|'<replacement>'|NEW.md|; s|'<old>'|HEAD|"; }
git -C "$tmp" init -q && mkdir -p "$tmp/docs" "$tmp/.claude/skills/x"
echo '{"skills": {"x": {}}}' > "$tmp/skills-lock.json"
echo 'see OLD.md' | tee "$tmp/docs/OLD.md" "$tmp/.claude/skills/x/OLD.md" > /dev/null
git -C "$tmp" add -A && git -C "$tmp" -c user.name=t -c user.email=t@t commit -qm x
echo more | tee -a "$tmp/docs/OLD.md" >> "$tmp/.claude/skills/x/OLD.md"
run() { (cd "$tmp" && bash -c "$(cmd "$1")"); }
check "the file list finds the repo's own file" docs/OLD.md "$(run 'git ls-files')"
check "the sweep finds the repo's own reference" 'docs/OLD.md:1:see OLD.md' "$(run 'git grep')"
check "the repo-owned files list leaves out the derived copies" docs/OLD.md "$(run 'git diff')"

finish
