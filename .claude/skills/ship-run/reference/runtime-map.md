# The runtime map: each role in each agent runtime

Ship names what it needs by role, and this file, with its script half
[`scripts/lib/runtime.sh`](../scripts/lib/runtime.sh), translates each role
into the **agent runtime**'s own tool, variable or path, so a role's runtime
names live in one place. Preflight refuses `runtime unknown: <detail>` where
neither runtime's markers are set, or both: a wrong default would apply the
wrong runtime's rules. Every Codex value is labelled **measured** (on Codex
0.173.0), **inferred**, or **not measured**.

## Script roles (answered by `lib/runtime.sh`)

| Role | Helper | Claude Code | Codex |
|---|---|---|---|
| Runtime markers | `ship_runtime` | `CLAUDECODE`, or `CLAUDE_CODE_REMOTE=true` | `CODEX_THREAD_ID` or `CODEX_CI` (measured, set even with the parent environment stripped) |
| Project root | `ship_project_root` | git's top level (`CLAUDE_PROJECT_DIR` names the main checkout even from a worktree) | git's top level; no project-dir variable is set (measured) |
| Cloud-sandbox marker | `ship_cloud_sandbox` | `CLAUDE_CODE_REMOTE=true` | none: Codex runs only locally, and `CODEX_CI` is set locally too (measured) |
| Skill folder, project and personal | `ship_skill_dir` | `.claude/skills`, `~/.claude/skills` | `.agents/skills` (measured: Codex does not read `.claude/skills`); `~/.agents/skills` (inferred) |
| Every runtime's project skill folder, for derived-copy readers | `ship_skill_dirs`, `ship_skill_copy_dir` | `.claude/skills` and `.agents/skills` | `.claude/skills` and `.agents/skills` (measured: `ship_skill_dirs` reads no runtime marker) |
| Skills CLI `--agent` value | `ship_skills_agent` | `claude-code` | `codex` (measured: skills 1.8.1 installs it to `.agents/skills`) |
| Project config folder | `ship_project_config_dir` | `.claude` | `.codex` (measured: its `hooks.json` is read) |
| User config folder | `ship_user_config_dir` | `$CLAUDE_CONFIG_DIR`, else `~/.claude` | `$CODEX_HOME`, else `~/.codex` (inferred: the Codex binary's own default) |

## Prose roles

| Role | Claude Code | Codex |
|---|---|---|
| Dispatch a subagent and collect its result | the `Agent` tool | `spawn_agent`, then `wait` (measured); the result comes back through the prompt's Report file |
| Load a composed skill | the `Skill` tool | not measured |
| Enter and leave the run's worktree | `EnterWorktree`, `ExitWorktree` | none: the session works at the printed path (inferred) |
| The edit guard an isolated session runs under | `EnterWorktree`'s guard on Edit, Write and git commands | the `workspace-write` sandbox under auto-review; its config, agents and git folders are read-only to children (measured) |
| Show the phases as tasks | `TaskCreate`, `TaskUpdate` | `update_plan` (inferred) |
| Run, then stop, a background timer | Bash with `run_in_background`, then `TaskStop` | not measured |
| Language server answers | `LSP`, rooted at the session's directory | none (inferred) |
| Write a file a script reads | the `Write` tool | `apply_patch` (inferred) |
| The merge-form guard | a `PreToolUse` hook in `SKILL.md`'s frontmatter | a project hook in `.codex/hooks.json` running the same script; a frontmatter hook never fires (measured) |
| Approvals with no human present | the auto-mode classifier | auto-review (measured: without it, commit and `gh` fail) |
| A personal skill over the project's copy | the personal copy wins | not measured |
| Personal instructions a run's standards bind over | `~/.claude/CLAUDE.md`, `~/.claude/rules/` | `~/.codex/AGENTS.md` (inferred) |
| A headless run for a live run | `claude -p` | `codex exec` (not measured: usage and exit codes) |
