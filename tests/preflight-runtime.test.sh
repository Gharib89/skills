#!/usr/bin/env bash
# preflight's agent-runtime detection (#1507): the runtime comes from the
# markers each runtime sets, a run whose runtime cannot be told apart is refused
# with a reason naming what was looked for, and on Codex, which sets no
# project-dir variable, the project root comes from git.
#
# Driven over the Host fake inside a throwaway GitHub-origin checkout; every
# case starts from an environment holding no runtime marker and sets its own.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh HOME=$work/home
export GIT_ALLOW_PROTOCOL=file
mkdir -p "$repo/docs/agents" "$repo/sub/dir" "$SHIP_FAKE" "$HOME"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
printf '## Coding standards\n\ndocs/x.md\n' > "$repo/docs/agents/ship.md"
touch "$repo/sub/dir/.keep"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -qm seed
git -C "$repo" worktree add -q "$work/wt" -b wt
printf 'me\n'   > "$SHIP_FAKE/host_identity.1.json"
printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"
unset CLAUDECODE CLAUDE_CODE_REMOTE CODEX_THREAD_ID CODEX_CI

# <dir> [<VAR=value>...]: preflight none's JSON, run from <dir> with the markers.
pf() { local d=$1; shift; ( cd "$d" && env "$@" bash "$scripts/preflight.sh" none 2>/dev/null ); }
runtime_reasons() { jq -r '[.reasons[] | select(startswith("runtime unknown"))] | join("; ")'; }
looked='looked for CLAUDECODE or CLAUDE_CODE_REMOTE=true (Claude Code), CODEX_THREAD_ID or CODEX_CI (Codex)'

out=$(pf "$repo"); rc=$?
check "no marker is refused, naming what was looked for" \
  "runtime unknown: no runtime's marker is set; $looked" "$(runtime_reasons <<<"$out")"
check_rc "no marker is not actionable" 1 "$rc"

check "both runtimes' markers are refused" \
  "runtime unknown: both runtimes' markers are set; $looked" \
  "$(pf "$repo" CLAUDECODE=1 CODEX_CI=1 | runtime_reasons)"

# Each marker alone names its runtime, read from the skill folder the skill check
# looks in: tdd, which ship composes, is installed under .agents/skills only, so
# Codex finds it and Claude Code reports it missing.
mkdir -p "$repo/.agents/skills/tdd" && touch "$repo/.agents/skills/tdd/SKILL.md"
tdd_missing() { jq -r '[.reasons[] | select(startswith("skill missing: tdd;"))] | length'; }
for pair in CLAUDECODE=1:1 CLAUDE_CODE_REMOTE=true:1 CODEX_THREAD_ID=t:0 CODEX_CI=1:0; do
  check "${pair%%:*} alone tells the runtime: tdd missing x${pair#*:}" "${pair#*:}" "$(pf "$repo" "${pair%%:*}" | tdd_missing)"
done
rm -r "$repo/.agents"
check "CLAUDE_CODE_REMOTE other than true is no marker" \
  "runtime unknown: no runtime's marker is set; $looked" "$(pf "$repo" CLAUDE_CODE_REMOTE=false | runtime_reasons)"

# Codex: the project root from git, from a subdirectory and from a linked worktree.
root=$(cd "$repo" && pwd -P); wt=$(cd "$work/wt" && pwd -P)
check "on Codex, the root of the checkout run from a subdirectory" \
  "$root/docs/agents/ship.md" "$(pf "$repo/sub/dir" CODEX_THREAD_ID=t | jq -r .profile)"
check "on Codex, a linked worktree is its own root" \
  "$wt/docs/agents/ship.md" "$(pf "$wt/sub/dir" CODEX_THREAD_ID=t | jq -r .profile)"

# The helpers themselves, with no runtime marker set.
lib() { ( source "$scripts/_lib.sh" && "$@" ); }
for p in .claude/skills/a/SKILL.md .agents/skills/a/SKILL.md; do
  check "$p sits under a skill folder" "${p%/a/SKILL.md}" "$(lib ship_skill_copy_dir "$p")"
done
for p in .agents/skillsX/a .claude/skills-old/a skills/a/.claude/skills/b .claude/skills; do
  check "$p sits under no skill folder" "" "$(lib ship_skill_copy_dir "$p")"
done
LINK='mkdir -p .claude/skills .agents && { [ -e .agents/skills ] || ln -s ../.claude/skills .agents/skills; } && [ "$(readlink .agents/skills)" = ../.claude/skills ]'
pinned="o/r#$(printf '%040d' 0):x"
out=$(lib ship_missing_skill_reasons "$repo" "$pinned"); rc=$?
check_rc "with no runtime, the skill check fails rather than reading as all present" 1 "$rc"
check "with no runtime, the skill check prints nothing" "" "$out"
check_rc "a runtime with no column fails the skill check" 1 \
  "$(lib ship_missing_skill_reasons "$repo" "$pinned" gemini >/dev/null; echo $?)"
check "the repair line is the same under Codex as under Claude Code" \
  "skill missing: x; run $LINK && npx skills@1.8.1 add ${pinned%:x} --skill x --agent claude-code codex -y" \
  "$(lib ship_missing_skill_reasons "$repo" "$pinned" codex)"
check "a runtime passed in needs no marker" \
  "skill missing: x; run $LINK && npx skills@1.8.1 add ${pinned%:x} --skill x --agent claude-code codex -y" \
  "$(lib ship_missing_skill_reasons "$repo" "$pinned" claude-code)"

finish
