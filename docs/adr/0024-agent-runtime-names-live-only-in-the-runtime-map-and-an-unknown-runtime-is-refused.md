# Agent-runtime names live only in the runtime map, and an unknown runtime is refused

The owner wants `/ship-run` to run on Codex as well as on Claude Code, but the skill assumed Claude Code throughout: its prose named Claude Code tools (the subagent tool, the skill loader, the worktree enter and exit tools), its scripts read Claude Code environment variables (the project directory, the config directory and the cloud-sandbox marker), its skill paths pointed only at the Claude Code skill folder, and its merge-form guard was a hook in the skill's frontmatter, which Codex never fires. A full pass found about 30 such sites across the skill's main file, eight reference files and seven scripts (#1493). The first trial on Codex (#1480, PR #1501) needed a Claude Code thread to finish the hosted review round, the local review and the merge gate.

The skill is to name what it needs by role (a subagent, the project root, a skill load, entering the worktree), and one **runtime map** inside the skill to translate each role into the **agent runtime**'s own tool, variable or path. The map has two parts: a reference file mapping each role in the prose to each runtime's tool, and a script-library helper answering every runtime-dependent value (the runtime's name, the project root, the user config and skill folders, the cloud-sandbox marker). A test is to fail when a runtime-specific name appears anywhere else in the skill. The helper detects the runtime from the environment, Claude Code's own variables or Codex's `CODEX_THREAD_ID` or `CODEX_CI` (both measured as set under Codex 0.173.0, even with the parent environment stripped), and preflight refuses a run whose runtime it cannot tell, naming what it looked for.

## Considered Options

- **Inline conditionals at each site (rejected):** about 30 sites each grow a branch per runtime, and nothing stops the next Claude-only step from landing unbranched.
- **A Codex copy of the skill (rejected):** two copies of every phase drift, and a fix lands in one of them.
- **A general runtime interface (rejected):** a plug-in seam for runtimes nobody has asked for, beyond the two the owner runs.
- **Defaulting to Claude Code when the runtime is unknown (rejected):** a wrong silent default applies the wrong runtime's safety rules.
- **Role names, one runtime map, a test enforcing it, and refusal of an unknown runtime (chosen).**

## Consequences

The first slice (#1507) bears out these; the slices of #1493 that land the rest add each consequence they make true as an amendment.

- The script half of the map is `lib/runtime.sh`: no other file under ship's scripts reads a runtime's environment variable, and its skill and config folders are named only there, the worktree container `.claude/worktrees` included.
- Preflight refuses `runtime unknown` when neither runtime's markers are set, and also when both are, since one runtime started inside the other cannot be told apart.
- On Codex the project root comes from git, since Codex sets no project-directory variable (measured).
- Codex Cloud is out of scope, so only Claude Code's cloud-sandbox marker is read; `CODEX_CI` could not serve as a Codex one, since it is set locally too.
- On Codex the composed-skills check reads the project's `.agents/skills` folder, which Codex reads instead of `.claude/skills` (measured), and its install lines name the `codex` agent. Preflight's personal-skill shadow and merge allow-rule warnings run only on Claude Code.
- Parity on Claude Code is proved by the existing preflight, merge and cleanup tests run under a faked Claude Code environment, and the Codex branch by tests that fake Codex's markers.
- The repo's refresh line and each release build command install every skill for Codex as well (#1509). The Codex skill folder `.agents/skills` is the tracked link to `.claude/skills` (#1494), so both runtimes load one derived tree.
- On Codex the merge-form guard is a project hook in `.codex/hooks.json` running the same guard script; Codex's payload and exit-2 refusal match Claude Code's (measured).
- Preflight's canary proves the guard fires on either runtime: the guard refuses `preflight canary` in every form, and a canary that runs stops the run with `guard not live`, naming where the runtime wires the guard. Codex skips an untrusted hook without a warning, so on Codex that names its `/hooks` trust step.

## Amended by #1508

The second slice bears out the enforcing test: `tests/runtime-names.test.sh` fails on a runtime tool name, a Claude Code or Codex environment variable, or a runtime's own folder anywhere under the skill outside `reference/runtime-map.md` and `scripts/lib/runtime.sh`. The changelog and retired-terms files are exempt as history, and so is `SKILL.md`'s frontmatter, since its merge-form-guard hook is Claude Code's own declaration and must name Claude Code's project-directory variable and folders. The prose names each tool by role, the runtime behaviour it once described (the edit guard, the language server's root, the report-file name a subagent may write, the PR a session counts) sits in the map under each runtime's column, and the merge-form guard reads the project skill folder from `lib/runtime.sh`.

## Amended by #1510

A Codex run stops at the merge gate: `merge` refuses with `codex-runtime` and merges nothing. Like `cloud-sandbox`, this is a hand-back: a human, or a Claude Code session the owner hands the PR to, merges the ready PR. A run whose runtime is unknown is not refused there, since preflight already stopped it. A Codex run needs auto-review mode, Codex's `workspace-write` sandbox with each approval request judged by its automatic reviewer: under `workspace-write` alone the main and worktree git directories are read-only and `gh` has no network (measured with `codex sandbox` on 0.173.0). So preflight on Codex probes a write into both git directories and stops `sandbox mode` when either fails, and a failed host call's `host-unreachable` detail names the mode too. `lib/runtime.sh` answers both, `ship_runtime_merges` and `ship_sandbox_mode`.
