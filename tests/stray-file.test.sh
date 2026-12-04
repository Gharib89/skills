#!/usr/bin/env bash
# scripts/stray-file-check.sh: the tracked paths this repo owns. Most cases
# build a checkout under a fresh root and track paths in it, because the
# subject is the index rather than the working tree: a stray nobody committed is
# not one. The fixtures track files without committing, which `git ls-files`
# reads and which needs no identity configured.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

fixture=$(mktemp -d); trap 'rm -rf "$fixture"' EXIT

# <case> <path>...: a checkout tracking each path; prints its path.
repo() {
  local d="$fixture/$1" p; shift
  rm -rf "$d"; mkdir -p "$d" || return 1
  git -C "$d" init -q || return 1
  for p in "$@"; do mkdir -p "$d/$(dirname "$p")" && : > "$d/$p" || return 1; done
  # -f as well as -A: `git add` obeys the user's `core.excludesFile`, so a
  # global ignore carrying a scratch pattern would leave a fixture's own stray
  # untracked and fail the case below on correct code, on that machine alone.
  git -C "$d" add -Af || return 1
  printf '%s' "$d"
}
rc_of()  { bash scripts/stray-file-check.sh "$1" >/dev/null 2>&1; printf '%s' "$?"; }
out_of() { bash scripts/stray-file-check.sh "$1" 2>/dev/null; }

# The real tree, so a stray committed here fails a case rather than leaving
# every synthetic fixture green.
check_rc "the current tree tracks nothing stray" 0 "$(rc_of .)"

d=$(repo owned skills/ship-run/SKILL.md .claude/skills/ship-run/SKILL.md docs/agents/ship.md \
  scripts/local-gate.sh tests/run.sh .github/workflows/claude-review.yml \
  .codex/hooks.json .out-of-scope/note.md .release/ship-run.toml .gitattributes .gitignore AGENTS.md CLAUDE.md GLOSSARY.md skills-lock.json)
check_rc "a checkout of owned paths passes" 0 "$(rc_of "$d")"

d=$(repo codex-skills .claude/skills/ship-run/SKILL.md)
mkdir -p "$d/.agents"
ln -s ../.claude/skills "$d/.agents/skills"
git -C "$d" add -f .agents/skills
check_rc "the Codex skills link is an owned path" 0 "$(rc_of "$d")"

d=$(repo stray-root skills/ship-run/SKILL.md null.x)
check_rc "a stray root file fails" 1 "$(rc_of "$d")"
check "the message names the path" \
  "null.x: tracked outside the repo's top-level allowlist" "$(out_of "$d")"

d=$(repo stray-dir skills/ship-run/SKILL.md src/main.sh)
check_rc "a stray top-level directory fails" 1 "$(rc_of "$d")"
check "the message names the path, not the directory" \
  "src/main.sh: tracked outside the repo's top-level allowlist" "$(out_of "$d")"

# A tab in a tracked name: `git ls-files` C-quotes it unless the index is read
# NUL-delimited, and a quoted path has no top-level entry this can match, so an
# owned file would read as stray under a name the message misprints.
d=$(repo odd-name "docs/$(printf 'a\tb')")
check_rc "a tab in a tracked name is read whole" 0 "$(rc_of "$d")"

# Untracked is not tracked: scratch a run leaves in the tree is not a finding,
# which is what keeps this gate from firing on a worktree mid-run.
d=$(repo untracked skills/ship-run/SKILL.md); : > "$d/null.x"
check_rc "an untracked stray passes" 0 "$(rc_of "$d")"

# The tooling paths: a root outside any checkout, a root that is not there, and a
# root inside a checkout that is not its top. `git ls-files` answers that last
# one with paths relative to the subdirectory, which reads as every tracked file
# being stray, so the check refuses it rather than answering about a tree it was
# not given.
check_rc "a root that is not a checkout is tooling" 2 "$(rc_of "$fixture")"
check_rc "a root that does not exist is tooling" 2 "$(rc_of "$fixture/absent")"

d=$(repo subdir skills/ship-run/SKILL.md docs/agents/ship.md)
check_rc "a subdirectory of a checkout is tooling" 2 "$(rc_of "$d/docs")"

finish
