# Codex files

The two files [setup-skills](../SKILL.md) step 5 writes so a ship run works on Codex. A setup section re-run naming `codex-hook` or `codex-config` runs the matching one.

## Codex hook

`.codex/hooks.json`, the file that runs ship-run's merge-form guard on Codex shell calls, from [codex-hooks.json](../codex-hooks.json). Show the template's entry in the draft, then write it with `.claude/skills/setup-skills/scripts/codex-hook.sh .`: it creates the file, or merges the guard entry into the repo's own and keeps every other hook, and a rerun leaves the file as it is. Without it a Codex ship run stops at preflight's canary with `guard not live`.

## Codex config

`.codex/config.toml`, the entry that adds `~/.local/state/ship`, ship's record root, to Codex's `sandbox_workspace_write.writable_roots`, from [codex-config.toml](../codex-config.toml). Show the template in the draft, then write it with `.claude/skills/setup-skills/scripts/codex-config.sh .`: it creates that folder (Codex leaves a listed root that does not exist read-only), then creates the file, or merges the entry into the repo's own and keeps every other key, and a rerun leaves the file as it is. A file that already sets `writable_roots` is refused with the entry to add by hand. Without it a Codex ship run stops at preflight with `record root not writable`.
