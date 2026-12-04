#!/usr/bin/env bash
# Ship names what it needs by role, and its runtime map
# (skills/ship-run/reference/runtime-map.md, with scripts/lib/runtime.sh as its
# script half) translates each role into an agent runtime's own tool, variable
# or folder. So a runtime-specific name anywhere else under the skill fails:
# a tool name, a Claude Code or Codex environment variable, a runtime's own
# folder. The changelog and retired-terms files are history and exempt, and so
# is SKILL.md's frontmatter, which is Claude Code's own hook declaration.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

# A runtime tool name (the generic words only where they name the tool), an
# environment variable, or a runtime folder.
pattern='\b(EnterWorktree|ExitWorktree|TaskCreate|TaskUpdate|TaskStop|TaskList|TaskGet|ToolSearch|SendMessage|AskUserQuestion|TodoWrite|WebFetch|WebSearch|NotebookEdit|spawn_agent|update_plan|exec_command|write_stdin|apply_patch|run_in_background)\b'
pattern+='|`(Agent|Skill|Bash|Edit|Write|Read|Grep|Glob|LSP|Monitor)`'
pattern+='|\b(Agent|Skill|Bash|bash|Edit|Write|Read|Monitor) tool'
pattern+='|\bBash( (call|command|`)|\()|\bclaude_code\.'
pattern+='|\b(Edit|Write) (or|and) (Edit|Write)\b'
pattern+='|\bCLAUDE(CODE|_[A-Z_]+)\b|\bCODEX_[A-Z_]+\b'
pattern+='|(^|[^A-Za-z0-9_-])\.(claude|codex|agents)(/|\b)'

# <skill dir>: one `<file>:<line>:<text>` per runtime-specific name outside the
# map and the exempt files.
runtime_names() {
  local f rel
  while IFS= read -r -d '' f; do
    rel=${f#"$1"/}
    case $rel in
      CHANGELOG.md | retired-terms.md | reference/runtime-map.md | scripts/lib/runtime.sh) continue ;;
    esac
    if [ "$rel" = SKILL.md ]; then
      # Blank the frontmatter, keeping line numbers.
      awk 'NR == 1 && /^---$/ { fm = 1; print ""; next } fm && /^---$/ { fm = 0; print ""; next } { print (fm ? "" : $0) }' "$f"
    else
      cat "$f"
    fi | grep -nE "$pattern" | sed "s|^|$rel:|"
  done < <(find "$1" -type f -print0 | sort -z)
}

check "no runtime-specific name outside the runtime map" '' "$(runtime_names skills/ship-run)"

fx=$(mktemp -d); trap 'rm -rf "$fx"' EXIT
mkdir -p "$fx/reference" "$fx/scripts/lib"
for f in CHANGELOG.md retired-terms.md reference/runtime-map.md scripts/lib/runtime.sh; do
  printf 'EnterWorktree, CLAUDE_PROJECT_DIR and .claude/skills\n' > "$fx/$f"
done
printf -- '---\nhooks: "$CLAUDE_PROJECT_DIR/.claude/x"\n---\n\nEnter the worktree.\n' > "$fx/SKILL.md"
check "the map, the history files and the frontmatter are exempt" '' "$(runtime_names "$fx")"

# <text>: the hits for <text> planted in a reference file.
planted() { printf '%s\n' "$1" > "$fx/reference/x.md"; runtime_names "$fx"; rm "$fx/reference/x.md"; }
for t in 'then `EnterWorktree` it' 'call the Skill tool' 'the `Agent` tool' 'as its own Bash call' \
  'an Edit or Write to it' 'read $CLAUDE_CONFIG_DIR' 'when CODEX_CI is set' 'set CLAUDECODE' \
  'under .claude/worktrees/' 'in ~/.codex' 'the .agents/skills copy' 'spawn_agent, then wait' \
  'add Bash(x:*) to it' 'a Bash `cd` here' 'in claude_code.pull_request.count' \
  'a TodoWrite list' 'fetch it with WebFetch' 'run `Grep` on it' 'the `Glob` call' 'in the bash tool'; do
  check "a planted '$t' is named" "reference/x.md:1:$t" "$(planted "$t")"
done
for t in 'Write the summary.' 'the CLAUDE.md block' 'docs/agents/ship.md' 'run bash on it' 'macOS Bash 3.2 lacks it' 'wrapped, where Bash' 'subagents.' 'ship_skill_dir claude-code'; do
  check "'$t' is no runtime name" '' "$(planted "$t")"
done
printf 'stop the timer\n' > "$fx/SKILL.md"; printf '`TaskStop` it\n' >> "$fx/SKILL.md"
check "SKILL.md's body is checked" 'SKILL.md:2:`TaskStop` it' "$(runtime_names "$fx")"

finish
