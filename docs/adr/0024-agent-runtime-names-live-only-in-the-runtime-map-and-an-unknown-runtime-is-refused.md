# Agent-runtime names live only in the runtime map, and an unknown runtime is refused

The owner wants `/ship-run` to run on Codex as well as on Claude Code, but the skill assumed Claude Code throughout: its prose named Claude Code tools (the subagent tool, the skill loader, the worktree enter and exit tools), its scripts read Claude Code environment variables (the project directory, the config directory and the cloud-sandbox marker), its skill paths pointed only at the Claude Code skill folder, and its merge-form guard was a hook in the skill's frontmatter, which Codex never fires. A full pass found about 30 such sites across the skill's main file, eight reference files and seven scripts (#1493). The first trial on Codex (#1480, PR #1501) needed a Claude Code thread to finish the hosted review round, the local review and the merge gate.

The skill now names what it needs by role (a subagent, the project root, a skill load, entering the worktree), and one **runtime map** inside the skill translates each role into the **agent runtime**'s own tool, variable or path. The map has two parts: a reference file mapping each role in the prose to each runtime's tool, and a script-library helper answering every runtime-dependent value (the runtime's name, the project root, the user config and skill folders, the cloud-sandbox marker). A test fails when a runtime-specific name appears anywhere else in the skill. The helper detects the runtime from the environment, Claude Code's own variables or Codex's `CODEX_THREAD_ID` or `CODEX_CI` (both measured as set under Codex 0.173.0, even with the parent environment stripped), and preflight refuses a run whose runtime it cannot tell, naming what it looked for.

## Considered Options

- **Inline conditionals at each site (rejected):** about 30 sites each grow a branch per runtime, and nothing stops the next Claude-only step from landing unbranched.
- **A Codex copy of the skill (rejected):** two copies of every phase drift, and a fix lands in one of them.
- **A general runtime interface (rejected):** a plug-in seam for runtimes nobody has asked for, beyond the two the owner runs.
- **Defaulting to Claude Code when the runtime is unknown (rejected):** a wrong silent default applies the wrong runtime's safety rules.
- **Role names, one runtime map, a test enforcing it, and refusal of an unknown runtime (chosen).**

## Consequences

- Codex runs locally only; Codex Cloud and `cloud-ship` on Codex are out of scope.
- A Codex run never merges: `merge` refuses on Codex with its own codex-runtime stop branch, handed back the way the cloud-sandbox branch is, so the super agent may route the merge to a Claude Code thread. No Codex Cloud marker is needed, since `CODEX_CI` is set even locally.
- On Codex the project root comes from git, since Codex sets no project-directory variable (measured).
- The refresh adds the Codex agent, so each skill also lands as a derived copy in the project's `.agents/skills` folder, which Codex reads; Codex does not read `.claude/skills` (measured). The derived-copy rule (source and both copies in one commit) covers the new tree.
- The merge-form guard on Codex is a project hook in `.codex/hooks.json` running the existing guard script, whose payload and exit-2 refusal match Claude Code's (measured). Preflight proves the guard is live with a canary, a harmless non-bare gated call the guard must refuse, on both runtimes; not refused stops the run.
- A Codex run uses auto-review (workspace-write, each approval request judged by Codex's automatic reviewer). Preflight probes a write into the git directory and a host call, and stops naming the mode when either fails; under the default sandbox, commit fails on a read-only git directory and `gh` has no network (measured).
- Review subagents on Codex use its spawn and wait tools, named by role in the map, and return through the Report file their prompt names. Codex keeps its config, agents and git folders read-only to children (measured), so scratch directories sit outside them.
- Parity is proved by preflight and merge tests that fake each runtime's environment, which exercise the helper, and by a runtime axis on the ship-live-run verification: each scenario must reach the same result word on both runtimes.
