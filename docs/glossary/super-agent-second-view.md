### Super agent: second views

**Second view**:
The same fixed brief (critique of a finished document, or a take on a raw idea) sent to two vendors, a fresh-context Claude run and Codex, with Grok standing in once when Codex cannot run, whose blind reads become one comparison. It runs on the owner's "second view on <thing>", or automatically, once per document, when a `design` task settles on a `Result:` linking a spec or ADR draft, a Codex instance is ahead of pace and above its floors and a Claude one is above its floors (else skipped and counted). `second-view.sh` runs it headless and records a ledger entry with no thread. Never on a ship pull request: "review" stays a pull request's word.
_Avoid_: council, consensus, second opinion, second-vendor read, review

**Blind read**:
One reader's answer in a second view: at most 7 numbered points, one line each with its place in the document, written in its own read-only scratch worktree from the brief and the document alone, never seeing another reader's output or the discussion that produced the document.
_Avoid_: opinion, vote, review

**Comparison**:
The one merged answer of a second view: every point id of the blind reads sorted into Both raised, Only <vendor A>, Only <vendor B> and They disagree, each id exactly once (the script fails the run otherwise), posted as one comment on the issue or PR that holds the document with the raw reads collapsed, or as a file when there is neither. No ranking round, and the document is not revised unasked.
_Avoid_: consensus, verdict, summary

**Taken**:
A comparison point the owner turned into work by saying "take B3" in the pinned thread: it becomes a step-in or a task, and the trial table `second-view.sh` writes records it with its section. Taken points per second view, by section, are the scorecard's measure of whether the second vendor earns its quota.
_Avoid_: accepted, adopted, upvoted

**Trial**:
The first 8 two-read second views or 6 weeks, whichever ends first, whose taken points decide whether the automatic view stays.
_Avoid_: pilot, experiment
