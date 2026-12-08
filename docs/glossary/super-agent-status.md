### Super agent: the status block and needs

**Status block**:
The one report the owner reads, printed by every reconcile from the ledger alone and posted as printed in chat: the needs-you message first, then the rows `Merged`, `Finished` (each one-off task settled on its `Result:` line, listed once), `Running`, `Yours`, `Waiting` and `Reviewer limit`, an empty row left out, each ticket a link and each task or adopted entry marked as one, ending on the provider instance the super agent itself runs on. A wake where no row changed and no need was raised posts the **no-change line** in its place; a digest prints the whole block on the owner's "status", at the morning report and when the waiting list empties.
_Avoid_: report (prose written fresh on each wake), summary, dashboard

**No-change line**:
The one line a wake posts when no row changed and no need was raised, the text reconcile and the wake command end on in place of the status block: `No change: 1 needs you, 3 running, 2 waiting`, the need count first, a zero count left out (`No change` alone when all are), no clock time. The super agent posts it as printed and adds nothing; the scorecard counts it exactly.
_Avoid_: nothing changed, heartbeat, quiet wake message

**Needs-you message**:
The opening of the status block: every open need printed in full, blocking needs first, each its question with its ticket linked, a `Why:` line and its options numbered from 1 with the recommended one first (or where to answer it), at most 6 lines a need. It prints when the needs change or one is raised, and the owner answers `88 1`.
_Avoid_: Needs you row, push

**Blocking need**:
A need whose thread or the queue is stopped until the owner acts (a held call, a merge-gate hold, a scope fork, a stall at the cap), set by its reason word. It prints bold, before the offers, and is raised once more after 4 working hours open, never again.
_Avoid_: urgent need

**Offer**:
A need nothing waits on (an unqueued issue, a closed ticket's cleanup, an ask-first fix), set by its reason word; not the **Daily offer**, which intake lists in chat. It prints behind `Offer:` and is never reminded.
_Avoid_: suggestion, optional need

**Alert mark**:
A need's `alerted` time, set by the block that first prints it; a blocking need's one reminder sets `reminded`. Each is a line in `needs-alerts.jsonl`, which the scorecard counts.
_Avoid_: pushed mark

**Acknowledge mark**:
A ledger mark (`ledger ack <key> --reason <word>`) that quiets an escalate row needing nothing of the owner yet, with no need and no line in the block. It lapses when the entry's stage changes.
_Avoid_: "Nothing yet" need, snooze

**Away**:
The posture the owner types (`away`, `away until 17:00`, ended by `back`): "reach me on the phone for a blocking need". With no time it ends at the next start of work hours; a message from the owner while away gets its answer and does not end it. Typed in off hours, it opts that stretch into phone alerts.
_Avoid_: away mode, do not disturb

**Off hours**:
The posture the clock sets: a day outside the fleet file's `work_week` or a time outside its `work_hours`. It means "do not reach me": a blocking need raised then is alerted at the next start of work hours, and T3 Connect publishing is switched off for the stretch, on this machine and on each linked one. `back` typed in off hours keeps the owner present until work hours next end.
_Avoid_: night mode, quiet hours, away (the typed posture)

**Posture file**:
`posture.json` beside the ledger, written only by `posture.sh` and read by the scripts that judge posture, holding the owner's typed away or back; with the clock it gives the posture (present, away or off hours). The super agent runs `posture.sh` only on the owner's own `away`, `away until HH:MM` or `back`, asks about other words about leaving, and reads the posture with `posture.sh show`.
_Avoid_: away flag, presence

**Need thread**:
A small thread a script starts for one blocking need while the owner is away, so the phone shows it as a titled `Input` the owner can answer in place: titled with the need's action as a question, asking with the need's reason as the question's header chip and its options in order, ending on `Answer: <n>` or `Answer: other`. A field on the need in the ledger, never an entry, a row or a slot; the first answer wins, and a closed one is settled by the super agent.
_Avoid_: notify thread, alert thread, phone thread

**Away line**:
The one line each wake posts while away or in off hours, in place of the block: `Away since 13:50: 2 need you, 4 merged, 2 launched`, or `Off hours since 18:00: ...`, running totals since the posture began in the order need you, merged, launched, failed, a zero left out, no links.
_Avoid_: away summary, heartbeat

**Return digest**:
The digest posted on `back`, and the morning report after off hours: a bold `Back after <duration>` headline with the counts, every open need in full (blocking first), a `Since <time>` section of what merged, launched and failed, then the rest of the block with no `Needs you` row.
_Avoid_: catch-up, welcome back message, second morning report
