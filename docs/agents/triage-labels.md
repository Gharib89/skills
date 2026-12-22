# Triage Labels

The skills speak in terms of five canonical triage roles. This file maps those roles to the actual label strings used in this repo's issue tracker, and carries the dimension labels that sit beside them.

| Label in mattpocock/skills | Label in our tracker | Meaning                                  |
| -------------------------- | -------------------- | ---------------------------------------- |
| `needs-triage`             | `needs-triage`       | Maintainer needs to evaluate this issue  |
| `needs-info`               | `needs-info`         | Waiting on reporter for more information |
| `ready-for-agent`          | `ready-for-agent`    | Fully specified, ready for an AFK agent  |
| `ready-for-human`          | `ready-for-human`    | Requires human implementation            |
| `wontfix`                  | `wontfix`            | Will not be actioned                     |

When a skill mentions a role (e.g. "apply the AFK-ready triage label"), use the corresponding label string from this table.

Edit the right-hand column to match whatever vocabulary you actually use.

## Marker labels

A marker label says where an issue came from. It is not a triage role, so an issue carries one beside its role label.

| Label | Color | Description |
| --- | --- | --- |
| `retro` | `c5def5` | Filed by a retro run: classes of mistake that recurred across merged PRs |

A retro run files its issue with `needs-triage` and `retro`, and creates `retro` when the tracker lacks it. Later retro runs read every issue labelled `retro`, open or closed, to leave out a class already filed.

## Lane label

A lane label says where an issue can be shipped. It is not a triage role, so an issue carries it beside its role label.

| Label | Color | Description |
| --- | --- | --- |
| `local-only` | `bfd4f2` | Ship from a local checkout: a cloud sandbox cannot verify the change |

At triage, apply `local-only` beside the state role to an issue whose change is expected to edit Ship's prose: `skills/ship-run/SKILL.md` or a file under `skills/ship-run/reference/`, the files `ship-live-run`'s `Applies when:` names in [ship.md](ship.md). That Verification cannot run in a cloud sandbox, so a cloud fire would build the change and then hand the issue back; with the label, `select` passes over it there. An issue triage missed still ends in that Verification's `hand-off`.

## Dimension labels

Three dimensions beside the five triage roles. Triage stamps **at most one label per dimension**, at triage time, alongside the role label, so a maintainer glancing at the tracker reads off what kind of change an issue is, how big it is and how urgent it is without opening it.

Implementation order is **derived** from priority, size and blocking edges, and is never stored as a label: a rank label rots the moment a higher issue ships.

### Kind

What kind of change the issue asks for. Each label names the Conventional Commit type that grades the release, so the label read at triage is the type the PR title carries.

| Label | Type | Color | Description |
| --- | --- | --- | --- |
| `bug` | `fix` | `d73a4a` | Something isn't working |
| `enhancement` | `feat` | `a2eeef` | New feature or request |
| `documentation` | `docs` | `0075ca` | Improvements or additions to documentation |
| `refactor` | `refactor` | `8250df` | Behavior-preserving restructure, no functional change |
| `chore` | `chore` | `fef2c0` | Tooling, deps or housekeeping, no behavior change |

### Size

How much of the codebase the change moves: the effort a maintainer weighs before picking the issue up, not a time estimate.

| Label | Color | Description |
| --- | --- | --- |
| `XS` | `e4e4e7` | Trivial: one spot, minutes |
| `S` | `b4b4bb` | Small: surgical, about one file |
| `M` | `71717a` | Medium: multi-file or new path |
| `L` | `3f3f46` | Large: sweep or new module |
| `XL` | `18181b` | Extra-large: new subsystem, design-gated |

### Priority

How much it costs to leave the issue undone.

| Label | Color | Description |
| --- | --- | --- |
| `critical` | `b60205` | Production-breaking, no workaround |
| `high` | `d93f0b` | Broken functionality or active exposure |
| `med` | `fbca04` | Should do: value but not urgent |
| `low` | `0e8a16` | Nice to have: no urgency |
