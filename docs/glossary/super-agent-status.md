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
