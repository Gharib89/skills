### Super agent: handover and the folder

**Handover**:
The move from the running super agent thread to a fresh one it launches with a bearings file, refreshing a stale super-agent copy first; the old thread then settles and the owner pins the new one. It runs at the morning report on a day the loaded skill copy is stale and never otherwise, so the pin request comes once per release; compaction, not the handover, holds the context down. Only one super agent runs on a ledger at a time.
_Avoid_: rollover, rotation, daily handover

**Compact guard**:
The Stop hook (`scripts/compact-guard.sh`) in the super agent folder's generated settings that blocks the pinned thread's turn end once while its last call read more than 300k tokens of context, unless that turn already queued a compaction, naming the `compact_now` call to make and the instruction that holds the summary to what the ledger does not. It logs to `compact-guard.jsonl` and allows the stop when it cannot read the context. The owner's global smart-compact point is unchanged.
_Avoid_: auto-compact, context limit

**Bearings file**:
The Markdown file `handover.sh` writes from the ledger for the successor: the predecessor thread, the ledger, the skill versions, and the open entries, needs and waiting rows. It is a starting summary; the ledger stays the record.
_Avoid_: handoff notes, state dump

**Super agent folder**:
The folder the pinned super agent thread runs in, `super-agent/home` under `$XDG_STATE_HOME` (`~/.local/state` when unset), holding the generated `.claude/settings.local.json` and `.claude/settings.json` that `setup.sh --write` and every handover rewrite. Its settings reach only that thread, so they carry the super agent's hooks, starting with the state guard, and the cut that lowers its context floor. The owner creates its T3 project once.
_Avoid_: super agent workspace, pinned folder
