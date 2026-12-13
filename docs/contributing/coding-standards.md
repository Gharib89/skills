# Coding standards

The standards every change in this repo is reviewed against. The `code-review`
skill's Standards axis and every automated reviewer read this file; the ship
profile names it under `## Coding standards`. This file is the index: read the
reviewer section below whole, then the sub-file each area of your diff routes
to, and only those.

This repo ships bash and Markdown. Every file in it is read by an agent, so
prose is the product as much as the scripts are. **The source is `skills/`,
and `.claude/skills/` carries install output alone:** a change lands in
`skills/<name>/` and reaches `.claude/skills/` only through
`npx skills@1.8.1 add . --skill <name> --agent claude-code codex -y`.
**`.claude/skills/` is exempt from every rule here but the `derived-copies`
gate**, which holds the copy of each skill this repo writes byte-identical to
its source. The rest is
install output from other people's repos and is refreshed rather than edited, so
its prose and its em dashes are not this repo's to fix.

## Reviewer section

Every Reviewer reads this section, and so does the author self-reviewing.

**A finding needs its evidence.**

- **A claim about external behaviour cites a probe or a doc.** How a tool, an
  API or a format behaves (a `gh` flag, an Azure DevOps response, a CommonMark
  rule, a semantic-release option) is a finding only beside the exact command
  you ran and its output, or a link to the current doc. Without either, phrase
  it as a question; the author answers a question with one probe, where a wrong
  finding costs a rebuttal round.
- **A ShellCheck finding names its code and severity** (`SC2086`, `warning`),
  since the severity decides whether it fails: a landed script fails at `style`,
  and every other script only at `warning` and above, so a `style` or `info`
  finding outside the landed scripts is no failure. Whether a gate failed is the
  Local gate's JSON verdict to settle, never a reading of the diff: on a green
  head, a gate failure is not a finding.
- **A finding cites the rule by its bold lead.** The lead survives the next edit
  to the file; a line number or a paraphrase does not.
- **A finding anchors on `skills/<name>/`, never on `.claude/skills/<name>/`.**
  The derived copy is byte-identical by gate, so one defect is one thread.

**A diff that lowers the bar says so.** Five moves lower it: a test skipped or
deleted; assertions removed from a test that stays; a new suppression (a
`shellcheck disable`, an `eslint-disable`, a `noqa`, a `nosemgrep` or a
`gitleaks:allow`); a stub or an empty catch standing in for behaviour; and a
gate threshold or config loosened. Each is a finding unless the PR names it and
says why, because the diff shows the change and not the coverage it gave up.

**A contract the change alters has its callers found first.** Every caller,
test, fixture, config entry, export and string or dynamic reference that a
changed signature, return value or behaviour breaks is updated in the same diff,
its test, validation and error handling kept, and a fix lands once in the shared
code, not per caller. Grep the changed symbol across the tree before the first
edit, because a caller left unchecked breaks where the diff does not show it.

**Existing logic is searched for before it is written, and a second copy is
consolidated in the same diff.** Before writing a predicate, a pattern, a guard,
a parser or a helper, search the tree for one that does the same job, by what it
does and not only by its name. Where one exists, the change uses it, or moves it
to the place both callers read, and the PR body names the consolidation under
`## Special things to note`. A second copy left in the diff is a finding,
because agents wrote most of this codebase and its existing structure is not a
design to preserve. On #1290 a converter script re-typed a shape predicate and a
slash guard its skill's shared library already held, and on #1308 a script wrote
a second worktree branch-shape regex beside its own, though the issue said to
reuse it; each surfaced a round late, in the host review.

**A dependency the change adds says why the standard library and the repo's
installed dependencies do not serve.** Prefer what the language ships or the
repo already installs; a new dependency names, under the PR body's
`## Special things to note`, the concrete requirement neither meets, because
every one is a supply-chain and upgrade cost the repo carries for good.

**A delete keyed on a probe treats an unknown answer as keep.** A probe that
fails, times out or prints nothing has not said the target is unused or stale,
so the delete waits for a probe that answered. On #768 a failed GPU probe could
have removed the CUDA env in use.

**A file copied from upstream states its derivation and keeps its comments true
to its edits.** Record the source where a reader or a check finds it: a header
comment, or a field where the format has no comments. Rewrite every comment an
edit made false. On #765 CPU pins sat under comments that still said
"CUDA 12.8".

**A data file read at load is validated for shape, with a named refusal.** A
parse that succeeds says nothing about shape: valid JSON of the wrong shape
passes the parser and fails at the first use, far from the file, with an error
that names no file (a Node `TypeError`). The loader checks the shape it needs
and refuses by naming the file and the field. On #759 setup crashed that way.

**A check or fingerprint reads the recorded state and names every input the
output depends on.** A gate, guard or credit read judges what was voiced or
approved, not the live source (`script.json`, the cast, `over.html`, assets,
`excerpts.json`, symlinks), and its fingerprint covers every input the
delivered output depends on, so an edit after the check cannot pass unseen. On
#1025 the gate judged the live `script.json` narration, not the voiced text,
and the fix cap was keyed on `script.json` instead of the voice hash; on #1029
the render freshness hash missed `excerpts.json` and `claims.json` (also #1032,
#1038).

**Every read of external or user input has an empty-answer and a partial-input
case that refuses.** A reader handed empty, partial or unrecognised input exits
non-zero and says why; it never reports a clean result (criteria dropped, an
empty window, an empty answer). This holds in every language, JS gates
included; [shell.md](standards/shell.md)'s `A failed read is never a verdict`
is the shell form of it. Evidence: #959, #981, #985.

**A standard-library call is probed on the failing input before it is relied
on.** Name the real contract, not the assumed one, with one run of the call on
the input that would break it. `.map(path.basename)` passes the index as
`suffix` and throws (#1024); `split(sep, limit)` drops the remainder instead
of keeping it in the last element (#1040). `A claim about external behaviour
cites a probe or a doc` binds a reviewer's findings; this rule binds the
author's code.

**A skill never depends on Herdr or a second session.** When a run needs a
skill the Skill tool refuses, or one whose installed copy is stale, it reads
that skill's `SKILL.md` from disk and follows it in this session (#432).
`drive-session` is the exception, since Herdr is its subject.

**What the rules cover.** These are the scope facts reviewers most often got
wrong; each sub-file's rule holds inside them.

- **Portability scope.** The Bash 3.2 rule in shell.md binds `skills/` alone,
  because only it reaches consumer machines. Scripts under `scripts/` and
  `tests/` run in this repo alone and may require Bash 4, behind a version
  guard; they are not held to consumer portability.
- **Quoting exceptions.** Bash never word-splits or globs the right side of an
  assignment (`x=$y`, `local x=$1`), the word of a `case`, or an operand inside
  `[[ ]]` other than the right side of `=`, `==`, `!=` and `=~`, where an
  unquoted expansion is a pattern. An unquoted expansion in these places is not
  a finding.
- **The clock exception.** An elapsed-time bound proving a watchdog or timeout
  fired may read the real clock: its result does not depend on the time of day.
  The stub rule binds only results that do.
- **Split code spans.** An inline code span broken across a line wrap in
  hard-wrapped prose is house style, not a rendering defect.

## Routing by path

Always read [standards/release.md](standards/release.md), the glossary and
ADRs, the version grade, the PR title and body, commits, and adding a skill this
repo writes: every PR has a title, a body and commits. Then read each file below
whose condition a path in the diff meets. A Reviewer skips
[standards/gates.md](standards/gates.md), what the Local gate and the CI legs
already enforce, since a green gate settles its rules; the author reads it
before pushing, as does a Reviewer whose finding would turn on what a gate
checks.

- A diff touching a shell script (`*.sh`, or a shell block in a workflow):
  [standards/shell.md](standards/shell.md), the mechanic contract and its
  header, Bash 3.2, traps, host calls, quoting, failed reads and matching, and
  [standards/shell-state.md](standards/shell-state.md), state writes,
  state locks, caller-set roots, tool probes and the Git floor.
- A diff touching JavaScript (`*.js`, `*.mjs`, `*.cjs`, `*.jsx`): no language
  file, since every rule that binds Node code already sits in the reviewer
  section above, such as the `eslint-disable` suppression, the probe-keyed
  delete and the shape-validated data file.
- A diff touching `tests/` or a `*.test.sh`:
  [standards/tests.md](standards/tests.md), proving a test, fixtures, fakes and
  stubs.
- A diff touching Markdown (`*.md`: a skill's prose, a template, the glossary,
  an ADR, a doc): [standards/prose.md](standards/prose.md), self-contained
  skills, runnable recipes, vocabulary, claims and rule-shaped changes.
