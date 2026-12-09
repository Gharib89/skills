# Phases 3, 6 and 9: screenshots of the change

Read this file only when a `## Verification` entry carries `Screenshots:`; a
profile with none gets no `## Screenshots` section. The pictures are reviewer
evidence, not proof: none landing never changes a Verification's result and
never stops the run.

## Taking them (phase 3)

The entry runs with `SHIP_SCREENSHOTS_DIR` set to a new empty folder,
`<scratch>/screenshots/<head>/`, `<scratch>` being the directory `run-file
init` printed and `<head>` the commit it runs on; an entry
without the line runs without the variable. Ship takes no picture itself: the
`Run:` writes the PNGs there. Every run of the entry takes them again, a
re-run after a fix included ([verify.md](verify.md)), so the newest set is the
newest head's.

## Hosting and showing them (phase 6 on)

The body written at `open-pr` carries `## Screenshots` between `## Verification`
and `## Review`, reading `Pending: hosted once the PR is open.`, since the
set's home names the PR number. Right after `open-pr`, and after every later
run of the entry, host the newest set:

```sh
screenshots <pr> push <scratch>/screenshots/<head> --head <head> --lead "<the Screenshots: line's text>"
```

It pushes every PNG to the orphan branch `ship-screenshots` under
`<pr>/<head>/` (ADR 0026), never the PR branch, and writes the section file it
answers with as `section_file`: the line's text, then each image under its file
name, folded into a `<details>` block past three. Write it with
`update-pr-body <pr> --section Screenshots --drop-records --body-file
<section_file>`, since a fold left by the previous set would otherwise stay.

**None taken.** A `not_taken` answer (no PNG written, or a host with no image
hosting: Azure DevOps), or an entry that took its `Without it:` and never ran,
makes the section `Not taken: <why>.`: `push` writes its own, and for an entry
that never ran, write that line to a file and publish it with the same
`update-pr-body` call. Either way, add
`- Screenshots not taken: <why>` to `## Needs attention`. The run carries on.

## Pruning them (phase 9)

At the merge gate, in either lane and before the summary, run `screenshots
<pr> prune`. It keeps the PR's newest set, the one the body shows, and drops
the older ones; their links are pinned to commits, so they still resolve. The
summary names what it kept and dropped. A failure adds `- Screenshots not
pruned: <why>` to `## Needs attention`, and the run carries on. `merge` prunes
again after the merge, for a set pushed after the gate, and reports
`screenshots_pruned`: a `false` there is a step to re-run like any other in
`merge`'s answer.
