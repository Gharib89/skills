#!/usr/bin/env bash
# Ship library: the runtime map's script half. Sourced by ../_lib.sh, never run.
#
# The agent runtime is the coding-agent program a run executes in: Claude Code
# or Codex. Every value a script needs that differs between them is answered
# here, and no other file under ship's scripts reads a runtime's environment
# variable or names a runtime's own skill or config folder (ADR 0024). The
# prose half, ../../reference/runtime-map.md, lists each role with both
# runtimes' values; a role added here gets its row there.

# Every runtime the map has a column for.
SHIP_RUNTIMES='claude-code codex'

# ship_runtime: prints `claude-code` or `codex`, read from the markers each
# runtime sets in the shell it runs a command in: Claude Code's `CLAUDECODE`, or
# `CLAUDE_CODE_REMOTE=true` in its cloud sandbox; Codex's `CODEX_THREAD_ID` or
# `CODEX_CI` (both measured as set under Codex 0.173.0, even with the parent
# environment stripped, #1493). When neither runtime's markers are set, or both
# are (one runtime started inside the other), prints the detail of preflight's
# `runtime unknown` reason, naming what it looked for, and returns 1: a wrong
# default would apply the wrong runtime's rules.
ship_runtime() {
  local cc=false cx=false
  { [ -n "${CLAUDECODE:-}" ] || [ "${CLAUDE_CODE_REMOTE:-}" = true ]; } && cc=true
  { [ -n "${CODEX_THREAD_ID:-}" ] || [ -n "${CODEX_CI:-}" ]; } && cx=true
  case $cc$cx in
    truefalse) echo claude-code; return 0 ;;
    falsetrue) echo codex; return 0 ;;
    truetrue) printf "both runtimes' markers are set" ;;
    *) printf "no runtime's marker is set" ;;
  esac
  printf '; looked for CLAUDECODE or CLAUDE_CODE_REMOTE=true (Claude Code), CODEX_THREAD_ID or CODEX_CI (Codex)\n'
  return 1
}

# ship_project_root: the root of the checkout the caller runs in, from git on
# every runtime. Codex sets no project-dir variable (measured, #1493), and
# Claude Code's names the main checkout even from inside a worktree, where a
# run is governed by its own branch's files.
ship_project_root() { git rev-parse --show-toplevel 2>/dev/null; }

# ship_cloud_sandbox: true inside a cloud sandbox, which Claude Code on the web
# marks with CLAUDE_CODE_REMOTE=true. Codex runs only locally (ADR 0024), so no
# Codex marker counts; `CODEX_CI` is set even locally. Read without
# ship_runtime, so a sandbox is told apart even where the runtime is not.
ship_cloud_sandbox() { [ "${CLAUDE_CODE_REMOTE:-}" = true ]; }
# The marker as a stop reason names it.
# shellcheck disable=SC2034  # read by merge
SHIP_CLOUD_SANDBOX_MARKER='CLAUDE_CODE_REMOTE=true'

# ship_skill_dir [<runtime>]: the folder, relative to a project root or to the
# home directory, that <runtime> (default: this run's) loads skills from: the
# project's derived copies, and a user's personal skills under $HOME. Returns 1
# for a runtime the map has no column for.
ship_skill_dir() {
  local rt=${1:-}
  [ -n "$rt" ] || rt=$(ship_runtime) || return 1
  case $rt in
    claude-code) echo .claude/skills ;;
    codex) echo .agents/skills ;;
    *) return 1 ;;
  esac
}

# ship_skill_dirs: every runtime's skill folder, one per line. A file under one
# in a project is an installed copy of a skill (derived from `skills/<name>/` or
# vendored), never a source, whichever runtime this run is.
ship_skill_dirs() {
  local rt
  for rt in $SHIP_RUNTIMES; do ship_skill_dir "$rt"; done
}

# ship_skill_copy_dir <path>: prints the skill folder of ship_skill_dirs that
# the repo-relative <path> sits under, and returns 1 for a path under none.
ship_skill_copy_dir() {
  local d
  while IFS= read -r d; do
    case $1 in "$d"/*) echo "$d"; return 0 ;; esac
  done < <(ship_skill_dirs)
  return 1
}

# ship_skills_agent [<runtime>]: the `--agent` value the skills CLI installs a
# skill for <runtime> (default: this run's) under.
ship_skills_agent() {
  local rt=${1:-}
  [ -n "$rt" ] || rt=$(ship_runtime) || return 1
  case $rt in
    claude-code | codex) echo "$rt" ;;
    *) return 1 ;;
  esac
}

# ship_project_config_dir [<runtime>]: the folder, relative to a project root,
# holding <runtime>'s project settings.
ship_project_config_dir() {
  local rt=${1:-}
  [ -n "$rt" ] || rt=$(ship_runtime) || return 1
  case $rt in
    claude-code) echo .claude ;;
    codex) echo .codex ;;
    *) return 1 ;;
  esac
}

# ship_user_config_dir [<runtime>]: the absolute folder holding <runtime>'s user
# settings, each runtime's override variable first, /nonexistent standing in for
# an unset HOME so a read finds nothing rather than the filesystem root.
ship_user_config_dir() {
  local rt=${1:-}
  [ -n "$rt" ] || rt=$(ship_runtime) || return 1
  case $rt in
    claude-code) echo "${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}" ;;
    codex) echo "${CODEX_HOME:-${HOME:-/nonexistent}/.codex}" ;;
    *) return 1 ;;
  esac
}
