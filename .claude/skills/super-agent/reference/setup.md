# Setup

## Contents

- [Steps](#steps)
- [The guard hook](#the-guard-hook)
- [The context floor cut](#the-context-floor-cut)
- [Cursor, Grok and Antigravity](#cursor-grok-and-antigravity)
- [Fleet repo entries](#fleet-repo-entries)
- [Fleet keys the owner sets](#fleet-keys-the-owner-sets)
- [The super agent's own tier](#the-super-agents-own-tier)
- [Re-runs](#re-runs)

The fleet file is defined in SKILL.md's `## Setup`; `scripts/` is under this
skill's base directory.

## Steps

1. Call `orchestrator_capabilities` and save its answer to a file, then run
   `scripts/setup.sh --propose --instances <file> --settings <settings>`;
   pass both to every later `--propose` and `--write` too. `<settings>` is T3's
   own `settings.json` in its userdata directory: a capabilities row has no
   home path, so each Claude instance's account directory is read from it.
   When the file already holds providers and no instance list arrives (no
   `--instances`, or an answer with no rows), setup adds and drops no provider
   key, refreshes the probed facts on the ones it keeps, and warns, since it
   cannot tell which providers T3 has.
2. Setup measures each reachable linked machine itself: it runs
   `scripts/probe.sh` there over the machine's tested `ssh` string (`bash -s --
   --json`, the script text on stdin, since that machine has no checkout of this
   repo) and merges the JSON line it prints. No thread is launched. A machine
   whose ssh test failed (an `ssh_refused` row) or whose probe failed (a
   `warnings` line) is not measured: it keeps its previous facts and is probed
   on the next run.
3. Show the owner the proposal: each machine's slots,
   the thresholds, the `work_week` (weekday numbers in week order, 0 is
   Sunday; proposed Monday to Friday) and `work_hours` (one local range,
   proposed `09:00-18:00`), each of `instances` with its driver,
   instance id, quota source and auth result, each provider marked
   `unavailable` with its `reason` (a `cursor` or `grok` instance is `unknown`,
   not `unavailable`: no CLI prints its usage, `grok usage` points to `/usage`
   inside grok; grok's auth is read by grepping `grok models`; a `cursor`
   instance's is T3's row alone, empty `constraints` is `ok`, because `agent` on
   PATH can be the Grok binary),
   and every line of `warnings` (a failed probe over ssh
   lands there; so does a Claude instance with no
   `env.CLAUDE_CONFIG_DIR`: with none it reads the default account, so each
   extra account needs its own; so does a `t3 connect status` that fails or
   does not say `Publish agent activity: enabled`, since the phone then gets
   nothing, unless the posture has publishing off, as in off hours).
   Each provider carries `weekly_weight` 1 and the file `five_hour_floor` 0.1
   and `weekly_reserve` 0.05; a codex instance also its own `five_hour_floor`
   0.3 and `weekly_reserve` 0.1, which a Codex review request is declined under.
   Ask the owner for each instance's weight: the
   number of times larger its weekly quota is than their smallest instance's
   (40% of a seat three times the size is more work than 60% of the small
   one), and whether to change the floor and the reserve, fractions under
   which route skips an instance and, on a codex instance, the quota check
   declines a review. Show the **routes table** (`routes`) setup
   wrote: each job kind's ordered driver, exact model id and effort
   ([routing](routing.md)). A `warnings` line names an entry whose model no
   instance of its driver lists; ask the owner for the current id. A re-run
   keeps the owner's table, so after a model release edit `routes`. A
   provider's old `models` key stays and route does not read it: move its
   model ids into `routes`. A provider's `route: false` keeps that instance out
   of route's own picks; the owner can still name it with `--instance`. Route
   ignored that key before, so a fleet file that still holds it from then now
   has that instance skipped: show each such provider and ask the owner to keep
   or delete the key. Cursor and Grok launch only when named with `--instance`.
   Show each machine's `ssh` string and each `ssh_refused` row. A linked
   machine's string is proposed from its own T3 host name and recorded only
   after a key-only test passes; a new machine whose test fails is not added.
   For a refused one, offer the owner the saved-machines list
   (`herdr machine list`, `~/.ssh/config`) to pick from, and pass only the
   string they pick as `--ssh <machine>=<string>`. `unknown-host-key` means
   the owner connects once by hand first: setup never accepts a new host key. A
   machine the owner wants to check but not place work on is added with
   `--check-only <machine>=<string>`.
4. Ask the owner to confirm or adjust it, the `work_week` and `work_hours` set
   to their own working days and hours (the morning report, the retro and
   [off hours](status-block.md#away-and-off-hours) follow them). After the yes,
   run it again with `--write` and the same flags, then apply the
   owner's adjustments by editing the written file.
5. Tell the owner to keep the fleet file in their dotfiles, so every machine a
   super agent may start on has it. Setup records this machine's `hostname` in
   its entry, and `launch` takes as `--machine` only the key whose entry holds
   the hostname of the machine it runs on (the key itself where an entry
   records none): any other key is a tooling error and launches nothing.
6. Read `home` in the `--write` answer ([the guard hook](#the-guard-hook)):
   tell the owner each of its `needs` lines and, unless `t3_project_list`
   already shows a project whose workspace is its `folder`, to create one
   there once, in full access. The next handover
   launches the super agent there.

## The guard hook

`setup.sh --write` and every handover rewrite the **super agent
folder**'s generated `.claude/settings.local.json` (`super-agent/home` under
`$XDG_STATE_HOME`, `~/.local/state` when unset): its PreToolUse entry is
the state guard, `scripts/guard.sh`, which refuses
a hand write to the ledger, fleet or quota file (an Edit, a Write, a
redirection or an `mv`) and names the script to use, and its Stop entry is the
watch guard, `scripts/watch-guard.sh`, which refuses a turn end once while
`watch.sh --ledger <ledger> --owed` says a watcher is owed and names the
wake command to run (it logs each block and pass to `watch-guard.jsonl`
beside the ledger). Its command ends `|| true`, since a Stop hook's exit 2
blocks the stop and the guard's usage error must never do that. A second
Stop entry is the
compact guard, `scripts/compact-guard.sh`, which blocks a turn end once while
the transcript's last call read more than 300k tokens of context, unless that
turn already queued a compaction, and names the
`compact_now` call to make, its instruction holding the summary to what the
ledger does not (the owner's unanswered asks and rulings not yet recorded); it
logs to `compact-guard.jsonl`, allows the stop when it cannot read the context,
and its command ends `|| true` for the same reason. The point is the pinned
thread's alone, since the hook lives in this folder. A third PreToolUse entry
is the call guard, `scripts/call-guard.sh`, which refuses a send into a thread
the ledger does not hold or the owner runs or steers
([handing over](handing-over.md#the-call-guard)); unlike the others its
command does not end `|| true`, since its exit 2 is the refusal, and it logs
to `call-guard.jsonl`. Two more entries serve
[an owner question](owner-question.md): the question flag,
`scripts/question-flag.sh` (UserPromptSubmit), and the observe hook,
`scripts/observe.sh` (a second PreToolUse entry, every tool); both end `|| true`
for the same reason, and both log to `question-flag.jsonl`. The file is
generated whole, so a hand edit there is lost on the next rewrite. A refusal
means an override has no flag yet: report it to the owner, never work around it.
Only the pinned thread runs in that folder, so the hook reaches no other
session.

`scripts/guard.sh --status` reads that file: `installed` is `true` when it
holds the entry for this copy of the script, and `stale` lists each guard
entry an older install left in `~/.claude/settings.json`, the line the owner
removes there (it would fire in every session); `stale.unreadable` is true
when that file is no JSON object, so no entry could be checked. Each is also a
`needs` line in `home`. Run `--install` only when a `needs` line names the
missing hook or the wake timer: it adds the entry to the folder's file, or to
the file `--settings` names, and prints the wake timer's unit files and enable
line.

## The context floor cut

The same rewrite writes the folder's `.claude/settings.json`, the cut that
lowers the pinned thread's **context floor** from 65.0k tokens (measured, with
about 36k of it never used) to a target of 32k:

- it denies `Artifact`, `Agent`, `Workflow`, `ListAgents` and
  `ShareOnboardingGuide` (`AskUserQuestion` stays);
- it excludes the global rules files, everything under `rules/` in the config
  root the pinned thread runs under (`~/.claude` by default; the global
  CLAUDE.md stays);
- it switches off every skill but `super-agent`, and sets to false in
  `enabledPlugins` each installed plugin whose skill it switches off (the
  override does not reach a plugin's skills, measured), except `smart-compact`
  and `t3-code`;
- it denies every MCP server but `t3-code` and `smart-compact`.

The skills come from the first request of the newest transcript that loaded this
skill, the servers from `claude mcp list`. Each list keeps what the file already
holds, so a skill or server added later is cut at the next rewrite and raises
`floor.fresh` until then. A failed read (`claude mcp list`, or one with no
server parsed in it, the listing, a cut file or `skills.json` that is no JSON
object) writes no cut and raises a need. When no listing, found or saved,
names a skill to switch off, the rest of the cut is written and a need says to
run `scripts/setup.sh --write` from the pinned thread.

A task launch still names a skill: `scripts/skills.sh` prints each one with its
one-line description, from the listing setup saved. A skill already switched
off keeps the description it had when the cut took it out, since later listings
no longer show it; the launch passes only the name, and the launched thread
reads the skill as it is now.

The cut is a **two-week trial** from the handover that first writes it. One
command line undoes it, and the hooks stay, since they live in the other file:

```sh
d=${XDG_STATE_HOME:-$HOME/.local/state}/super-agent/home
: > "$d/cut-off" && rm -f "$d/.claude/settings.json"
```

While `cut-off` exists, every rewrite deletes the cut instead of writing it;
deleting `cut-off` restores it at the next rewrite. The scorecard counts, per
day, every call or ToolSearch query that names a denied tool, a denied server or
a switched-off skill (`denied.calls`; the review sums the week). A count above 0
goes to the weekly review, which fixes the miss in a script or the fleet file;
an item returns to the context only if neither can carry it. At two weeks the
weekly review settles the trial: it keeps the cut when every miss was fixed that
way and `floor.fresh` held near its target, and otherwise writes `cut-off`.

## Cursor, Grok and Antigravity

They have no quota read, so route never picks one on its own: they launch only
when the owner names the instance (`--instance <id>`). A null `model` in route's
answer (also `wanted_model`, `options`) means omit that key from
`modelSelection` and launch on the instance's own default; `--model <id>` names
one.

## Fleet repo entries

Setup does not write these; the owner adds them by hand. A `repos` object keys
each repo by `<owner/name>`, and an entry may hold, beside a machine pin
([placement](placement.md)):

- `max_ships`: a whole number of at least 1, the **ship cap**. At most this many
  tickets of the repo run at once, counting every open one, ship and triage, on
  every machine. 3 when unset. A launch over it waits, the cap in its reason; a
  value that is not a whole number at least 1 is a tooling error.

No line in the fleet file reaches a supervised thread: its launch message is the
invocation, a `/triage` thread's contract line and an optional note
([step-ins](step-ins.md#the-launch-message)).

## Fleet keys the owner sets

Each is optional: a fleet file without it keeps the default.

- `merge_gate_ruler`: `owner` (default) or `super-agent`, who rules on a
  merge-gate hold no standing waiver or ruling matches. Any other value is a
  tooling error from `launch.sh`, which launches nothing until it is fixed
  ([step-ins](step-ins.md#the-step-ins)). With `super-agent`, tell the owner
  to set `Merge-gate ruler: super-agent` under `## PR` in each fleet repo's
  ship profile, `docs/agents/ship.md`: a run admits your ruling on its hold
  only where its own profile names you, and waits for the owner elsewhere.
- `notify`: `{command, delay}`, the alarm the wake timer runs when a wake
  draws no reconcile within the delay
  ([watching](watching.md#the-wake-timer) has its shape).
- `need_thread`: `{command, fallback, wait}`, the start of a [need
  thread](status-block.md#need-threads) and its notify-only fallback, each a
  shell command reading the message on stdin with `$SA_NEED_TITLE` and
  `$SA_NEED_PROJECT` set and printing `t3 thread start --json`'s output, and
  `wait` the seconds a start has to raise its question (300). Absent, the start
  is Claude on Haiku and the fallback Codex on `gpt-6-luna`.
- `repos.<owner/name>.machine`: pins the repo to one machine key
  ([placement](placement.md#the-rules)). `machines.<m>.slots`: the machine's
  slot count. Edit both with `scripts/fleet.sh`, not by hand.

## The super agent's own tier

Run the super agent's own thread on Sonnet with high effort: it routes, reads
summaries and records, work that needs no larger tier. The owner sets it in T3
Code, in the model selection of the super agent thread (or when launching it);
a running super agent never changes its own model. Tell the owner this at the
end of setup. The status block's `Super agent on <instance>` line shows which
provider instance the thread runs on.

## Re-runs

Setup runs only here, on the super agent's machine. The owner edits the file by
hand for anything setup proposed (slots, thresholds, active repos, waivers,
`work_week`); a re-run keeps those edits for a machine probed before and
refreshes only the probed facts (`proposed_slots` shows what a fresh measure
would set), while a machine never probed takes the computed slots. One edit
is not kept: a `last-fix-after-cap` waiver still holding the old default text
gets the current one, since that waiver never covered ship's local review; any
other text stays, named in a warning. An
unreachable machine keeps its previous facts and is probed on the next setup
that finds it reachable. An `unavailable` provider, or an instance whose
`auth` is `failed`, is a fact to report, not an error: name it with its reason
and carry on. A recorded `failed` carries `auth_source` and `auth_checked`:
`quota.sh` honors only a `t3`- or `launch`-sourced one (a thread that died at
launch, recorded by `fleet.sh --fleet <fleet> auth-failed`) under 24 h old, so
an instance that signed back in routes again without a hand edit. A provider
entry keyed by an instance T3 reports disabled is removed from the file,
whatever its key; one keyed by an instance T3 no longer lists is removed
unless it is CLI-named or no T3 row shares its driver. A driver T3 lists only
disabled gets no CLI-named entry either. `removed` in the answer names every
key setup dropped, legacy CLI keys included. Setup
runs on Linux only (GNU `nproc`, `free`, `timeout`).
