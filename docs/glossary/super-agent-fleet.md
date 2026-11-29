### Super agent: fleet and placement

**Fleet file**:
The owner's user-scope file, written by the super agent's setup step and carried to every machine, that lists what the super agent may use: each linked machine with its capabilities and slot count, each provider instance with its quota read and auth result, the GitHub accounts, the active repos (each with its ship cap and machine pin), the default standing waivers, who rules on a merge-gate hold, the notify command and the **routes table**. Each linked machine also carries its `ssh` string (`user@host` or a config alias), recorded only after a key-only test passed, and the file may hold a **check-only machine**. The skill itself names none of these, so it stays the same for every owner.
_Avoid_: config, inventory, profile (a ship profile is per repo)

**Machine check**:
One fixed, read-only check of a fleet machine over its `ssh` string, run by `machine-check.sh <machine> <check>`: `up`, `load`, `disk`, `gpu`, `t3`, `clis`, `process <name>` or `log <unit> [lines]` (at most 200). There is no free-form command and no sudo: a read denied to the user prints `needs-root`, and an unreachable host is one attempt that prints `unreachable` with SSH's reason and changes no placement. An asked check runs inline in the super agent's thread, and the call guard refuses a direct `ssh`, `scp` or `rsync` call, so the script is the only route.
_Avoid_: remote command, SSH probe, health check

**Recurring check**:
A read-only command the wake timer runs every N minutes (5 or more) with no model and no thread, recorded by `ledger.sh check` in the ledger's `checks` map, so it takes no slot. It wakes the super agent with one `Recurring check:` line only on a changed output, a threshold crossed, a command that starts failing or a missed run. "Tell me when X" ends on its first changed or crossed fire; "keep checking X" lasts until unchecked. Either expires after 30 days. It runs on the super agent's own machine; a machine check with a threshold is the only way it reaches another one. The digest lists the checks; the plain status block does not.
_Avoid_: monitor, alert, cron job, watch

**Check-only machine**:
A machine in the fleet file with an `ssh` string, no T3 environment id and `check_only: true`: a machine check reads it, and placement never puts work on it.
_Avoid_: monitored host, unlinked machine

**Provider instance**:
One T3 provider the super agent may launch on, named by T3's instance id: two Claude accounts are two instances of one driver, Pi another. Each is signed in and read for quota under its own account directory, so the fleet file keys its providers by instance id; two instances on one account read the same buckets, and agy, Pi and Antigravity draw on one account's buckets, so they are one quota. Routing picks an instance through the routes table and pace; the most weekly headroom only breaks a tie between two instances of one driver on the same side of pace. An instance's **weekly weight** (a number, default 1, the owner's) says how many times larger its weekly quota is than another's, so headroom is its weekly remaining times that weight. Each instance carries its own **quota floors**. Grok, Cursor and Antigravity get no quota read of their own (Antigravity's buckets are agy's), so route picks one only when the owner names it.
_Avoid_: account, provider (that is the driver), subscription

**Quota floor**:
A fraction an instance's quota may not fall under before work stops going to it: the weekly reserve (under it the weekly bucket is spent for the week, and it drops to 0 in the hour before that bucket resets, so the last of a week's quota is used) and the 5 hour floor, which holds for every driver that reads a 5 hour bucket. The fleet file's `five_hour_floor` (0.1) and `weekly_reserve` (0.05) set them for all instances, and a provider entry's own two keys beat them for that instance: setup proposes a codex instance `five_hour_floor` 0.3 and `weekly_reserve` 0.1. Routing skips an instance under either floor; the quota check declines under the same two. A bucket at 0 is separate: it skips whatever the floor.
_Avoid_: threshold, budget, limit (that is a usage-limit notice from the provider)

**Quota check**:
`review-check`, the super agent's decision whether one Codex review request goes out: this repo's ship profile names it as the Codex reviewer's `Quota-check:`, so ship asks it before every request and posts nothing on a decline (the reviewer is then `not reviewed: quota` and its fallback is driven). It declines under a **quota floor**, for a small diff while the weekly bucket is behind pace, or with a bucket at 0, and it fails open: a check that cannot read lets the request go out. Its steps and thresholds: the header of `skills/super-agent/scripts/review-check.sh`.
_Avoid_: review gate, quota gate, rate limiter

**Job kind**:
What a piece of work demands of a model, which picks its row in the routes table: `code`, `triage`, `research`, `review`, `text` (a bounded draft or summary) or `design` (a critique, a grill, a spec). A ship entry is always `code`; the super agent judges a task's and passes it to the launch, which refuses a task with none. Separate from an entry's kind in the ledger (`ship`, `triage`, `task`).
_Avoid_: task type, model class, tier

**Routes table**:
The fleet file's `routes`: each job kind mapped to an ordered list of driver, exact model id and effort, the `code` row keyed by Size. Setup writes the defaults and keeps the owner's edits; the route script holds no model id, and a missing or stale table (a schema other than the one route reads) fails by name. The first entry wins unless it is behind pace while a later entry is ahead; `text` ignores the order and takes the candidate furthest ahead of pace. A pick from a later entry is a **fallback**, recorded with its reason on the ledger entry and never asked.
_Avoid_: ladder, model map, routing config

**Ahead of pace**:
An instance whose weekly remaining, on the bucket the picked model draws from, is at or above the share of the week still to run before that bucket resets: it can spend faster than an even burn. A bucket with no readable reset counts as on pace.
_Avoid_: healthy, has headroom

**Behind pace**:
An instance whose weekly remaining, on the bucket the picked model draws from, is below the share of the week still to run: an even burn would exhaust it before the reset. A first entry behind pace gives way to a later entry that is ahead, and a raise that lands on one with no ahead-of-pace alternative is asked of the owner.
_Avoid_: low quota, under 50%

**Slot**:
One supervised thread a machine may run at once. The fleet file sets each machine's slot count as a ceiling, less the slots it keeps for the owner's messages (`reserve`, 1 on the super agent's own machine); a launch still checks the machine's free memory and load before it takes a slot. An interactive task takes none. The `fleet` script sets it. A slot bounds a machine; the **ship cap** bounds a repo.
_Avoid_: worker, lane, seat

**Placement**:
Choosing the machine a launch runs on: the super agent's own machine first, a GPU machine for GPU work, the next reachable linked machine that fits when one is down, and a row in the ledger's waiting list when none does, a launch over its repo's ship cap included. A repo the fleet file pins to a machine (a **machine pin**) is placed there alone, and waits when that machine is down or full. A linked machine's live load is read by running the probe over its `ssh` string, and one that cannot be read is skipped. Work is placed on a machine only through its T3 environment id, and only if the owner already linked it (ADR 0023).
_Avoid_: scheduling, load balancing

**Ship cap**:
The most supervised threads one repo may have open at once, across every machine, set per repo in the fleet file as `max_ships` (3 when unset). It counts every open thread of the repo, ship and triage alike, so a launch over it becomes a waiting row naming the cap. Different from a slot, which is a machine's ceiling.
_Avoid_: repo limit, concurrency limit, quota (that is a provider's)
