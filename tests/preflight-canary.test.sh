#!/usr/bin/env bash
# preflight's canary (#1509): `preflight canary` is a gated call the
# merge-form guard refuses in every form, so the run's canary call is refused
# when the guard is live, and when it runs instead the guard did not fire:
# it stops the run with a reason naming where the runtime's guard hook lives.
# Driven as a runtime does it: the configured hook reads the call first, and
# the call runs only when the hook lets it through.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

root=$PWD
scripts=$root/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
export HOME=$work/home
mkdir -p "$HOME"
unset CLAUDECODE CLAUDE_CODE_REMOTE CODEX_THREAD_ID CODEX_CI CLAUDE_CONFIG_DIR

# canary [<VAR=value>...]: the canary run directly, as it runs when no hook
# refused it; prints its exit code, its JSON in $work/out.
canary() { env "$@" bash "$scripts/preflight.sh" canary >"$work/out" 2>/dev/null; echo "$?"; }
reason() { jq -r '.reasons | join("; ")' "$work/out"; }

check_rc "a canary that runs on Claude Code stops the run" 1 "$(canary CLAUDECODE=1)"
check "it is not ok" false "$(jq -r .ok "$work/out")"
check "the reason names the guard and ship-run's SKILL.md frontmatter" yes \
  "$(grep -q '^guard not live: .*SKILL.md.*frontmatter' <<<"$(reason)" && echo yes || echo no)"
check_rc "a canary that runs on Codex stops the run" 1 "$(canary CODEX_THREAD_ID=t)"
check "the reason names the Codex hook file and its trust step" yes \
  "$(grep -q '^guard not live: .*\.codex/hooks\.json.*/hooks' <<<"$(reason)" && echo yes || echo no)"
check_rc "a canary with no runtime marker stops the run too" 1 "$(canary)"
check "naming the unknown runtime" yes "$(grep -q '^runtime unknown: ' <<<"$(reason)" && echo yes || echo no)"
check_rc "the canary takes no other argument" 2 \
  "$(CLAUDECODE=1 bash "$scripts/preflight.sh" canary --unattended >/dev/null 2>&1; echo $?)"

# A project carrying both runtimes' hook wiring, its guard copies in place, each
# with the runtime map's script half it sources.
proj=$work/proj
mkdir -p "$proj/.codex"
git -C "$proj" init -q
for d in .claude .agents; do
  mkdir -p "$proj/$d/skills/ship-run/hooks" "$proj/$d/skills/ship-run/scripts/lib"
  cp skills/ship-run/hooks/merge-form-guard.sh "$proj/$d/skills/ship-run/hooks/"
  cp skills/ship-run/scripts/lib/runtime.sh "$proj/$d/skills/ship-run/scripts/lib/"
done
cp .codex/hooks.json "$proj/.codex/"
cc_hook=$(sed -n "s/^ *command: '\(.*\)'\$/\1/p" skills/ship-run/SKILL.md)
cx_hook=$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$proj/.codex/hooks.json")
call="cd . && $scripts/preflight.sh canary"

# turn <runtime> <project>: the runtime's turn on the canary call: its hook
# reads the call, and exit 2 refuses it; any other exit runs it. Prints
# `refused`, or the canary's own exit code.
turn() {
  local rt=$1 dir=$2 hook env rc
  case $rt in
    claude-code) hook=$cc_hook env=CLAUDECODE=1 ;;
    codex) hook=$cx_hook env=CODEX_THREAD_ID=t ;;
  esac
  (cd "$dir" && env "$env" CLAUDE_PROJECT_DIR="$dir" bash -c "$hook" >/dev/null 2>&1 \
    <<<"$(jq -n --arg c "$call" --arg d "$dir" '{hook_event_name: "PreToolUse", tool_name: "Bash", cwd: $d, tool_input: {command: $c}}')")
  rc=$?
  if [ "$rc" = 2 ]; then echo refused; return; fi
  (cd "$dir" && env "$env" bash -c "$call" >"$work/out" 2>/dev/null); echo "$?"
}

for rt in claude-code codex; do
  check "$rt: the live guard refuses the canary, so the run goes on" refused "$(turn "$rt" "$proj")"
done
rm "$proj/.claude/skills/ship-run/hooks/merge-form-guard.sh" "$proj/.agents/skills/ship-run/hooks/merge-form-guard.sh"
for rt in claude-code codex; do
  check_rc "$rt: with no guard the canary runs and stops the run" 1 "$(turn "$rt" "$proj")"
  check "$rt: its reason is guard not live" yes "$(grep -q '^guard not live: ' <<<"$(reason)" && echo yes || echo no)"
done

finish
