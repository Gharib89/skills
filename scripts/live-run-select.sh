#!/usr/bin/env bash
# The live-run paths a change to Ship's prose needs: the value of
# `LIVE_RUN_PATHS` for scripts/live-run-ship.sh, read off the files a checkout
# changed. The `ship-live-run` Verification in docs/agents/ship.md runs it.
#
#   scripts/live-run-select.sh <ship-source>
#   <ship-source>: the checkout under test, compared with its merge base with
#                  origin/HEAD, uncommitted and untracked files included
#
# A change to several files takes the union of their paths. SKILL.md, and a
# reference file the map does not name, take the driver's whole default set,
# read from its `paths=` line; a named path outside that set is added to it. The
# three mechanic-level paths run no prose, so only the default set holds them.
#
# stdout: the paths, comma-separated, each once
# exit:   0 paths printed · 1 the change touches no Ship prose, so no live run
#         is needed · 2 tooling, or a usage error
set -uo pipefail
[ $# -eq 1 ] || { echo 'usage: scripts/live-run-select.sh <ship-source>' >&2; exit 2; }
skill=skills/ship-run
# The pathspecs below are read from the checkout's root: in any other folder they
# match nothing, or a derived copy, and the answer would be wrong.
[ -f "$1/$skill/SKILL.md" ] && prefix=$(git -C "$1" rev-parse --show-prefix) && [ -z "$prefix" ] \
  || { echo "not the root of a ship source: $1" >&2; exit 2; }

# <file under reference/> <paths>. The paths are those whose checks judge what
# the file decides, set beside a count of which reference files 204 recorded
# fixture sessions read (2026-12-22, #1692; none was a merge-policy run). None
# read the last four, so their edit takes the happy path, which shows only that a
# plain run still reaches the merge gate.
map=$(cat <<'MAP'
audit.md audit
context-discipline.md happy,merge-policy,compaction
implement.md happy,defect,red
isolate.md happy,merge-policy
mechanics.md happy
merge-gate.md happy,merge-policy,audit
merge-gate-branches.md defect,merge-policy
pr-body.md happy
pr-body-collapse.md happy
review-loop.md happy
rework.md stranger-thread
runtime-map.md happy,merge-policy
screenshots.md happy
self-review.md happy
small-lane.md happy
spec-gaps.md defect,red
unattended.md happy,red,no-issue
verify.md happy,red
resume.md happy
review-loop-examples.md happy
review-unconverged.md happy
tracker-targets.md happy
MAP
)

full=$(sed -n 's/^paths=\([a-z,-]*\)$/\1/p' "$(dirname "${BASH_SOURCE[0]}")/live-run-ship.sh")
[ -n "$full" ] || { echo 'cannot read the default paths from live-run-ship.sh' >&2; exit 2; }
# --no-renames: a renamed file counts under its old name and its new one.
base=$(git -C "$1" merge-base HEAD origin/HEAD) \
  && changed=$(git -C "$1" diff --name-only --no-renames "$base" -- "$skill/SKILL.md" "$skill/reference") \
  && new=$(git -C "$1" ls-files --others --exclude-standard --full-name -- "$skill/reference") \
  || { echo "cannot read what $1 changed since origin/HEAD" >&2; exit 2; }

paths=""
while IFS= read -r f; do
  [ -n "$f" ] || continue
  p=$(awk -v f="${f#"$skill/reference/"}" '$1 == f { print $2 }' <<<"$map")
  paths+=",${p:-$full}"
done <<<"$changed
$new"
[ -n "$paths" ] || { echo "$1 changes no Ship prose: no live run needed" >&2; exit 1; }
tr ',' '\n' <<<"${paths#,}" | awk '!seen[$0]++' | paste -sd, -
