#!/usr/bin/env bash
# This repo is both the source of the shared skills and a consumer of them, so
# `.claude/skills/<n>` must be the bytes of `skills/<n>`. A change to a skill
# that was not followed by the refresh line fails here. `scripts/check.sh full`
# runs this as its `derived-copies` row, which scripts/local-gate.sh reports
# under the same name.
#
# The set of skills this repo writes is read from the lock's `source: "."`
# entries, and this script hardcodes none. Every other place that names the set
# must agree: each `skills/<n>/` is in the set, each skill in the set has a
# source, a derived copy and a `.release/<n>.toml`, and the release workflow's
# `SKILLS` list, its release-commit conditions and the `linguist-generated`
# lines in `.gitattributes` name the set exactly. Vendored entries are ignored.
#
#   scripts/derived-copies-check.sh [<root>]    <root> defaults to this repo
#
# stdout: one line per difference
# exit: 0 identical · 1 a difference · 2 tooling
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 2
root=${1:-$here/..}
cd "$root" || exit 2
[ -f skills-lock.json ] || { echo 'cannot read skills-lock.json' >&2; exit 2; }
skills=$(jq -r '.skills | to_entries[] | select(.value.source == ".") | .key' skills-lock.json | sort) \
  || { echo 'cannot parse skills-lock.json' >&2; exit 2; }

rc=0
for d in skills/*/; do
  [ -d "$d" ] || continue
  s=${d#skills/}; s=${s%/}
  grep -qxF "$s" <<<"$skills" || { echo "skills/$s is not a source \".\" entry in skills-lock.json; add --skill $s to the refresh line and run it"; rc=1; }
done
for s in $skills; do
  [ -f ".release/$s.toml" ] || { echo "missing release configuration: .release/$s.toml"; rc=1; }
  [ -d "skills/$s" ] || { echo "missing source: skills/$s"; rc=1; continue; }
  [ -d ".claude/skills/$s" ] || { echo "missing derived copy: .claude/skills/$s"; rc=1; continue; }
  diff -rq "skills/$s" ".claude/skills/$s" || rc=1
  # diff -rq compares content only. A mechanic that loses its executable bit
  # on one side passes that check and then fails at run time, so compare the
  # set of executable files too.
  diff <(cd "skills/$s" && find . -type f -perm -u+x | sort) \
       <(cd ".claude/skills/$s" && find . -type f -perm -u+x | sort) \
    || { echo "executable bits differ between skills/$s and .claude/skills/$s"; rc=1; }
  # A top-level script is an entry point the skill's prose calls directly, so it
  # ships executable; sourced helpers sit in subfolders or are named _lib.sh (#1635).
  for f in "skills/$s"/scripts/*.sh; do
    [ -f "$f" ] && [ "${f##*/}" != _lib.sh ] && [ ! -x "$f" ] || continue
    echo "not executable: $f, which the skill calls directly: chmod +x it in both trees"; rc=1
  done
done

# The workflow keeps its literal list, since a job's `if:` cannot read a file;
# this holds both of its copies to the lock, reading only the `SKILLS:` key and
# the `startsWith` lines, so a subject quoted in a comment is no condition.
wf=.github/workflows/semantic-release.yml
[ -f "$wf" ] || { echo "cannot read $wf" >&2; exit 2; }
want=$(tr '\n' ' ' <<<"$skills"); want=${want% }
got=$(sed -n 's/^ *SKILLS: //p' "$wf" | tr ' ' '\n' | sort | tr '\n' ' ') \
  || { echo "cannot read $wf" >&2; exit 2; }
got=${got% }
[ "$got" = "$want" ] || { echo "$wf SKILLS names $got, the lock's set is $want"; rc=1; }
got=$(sed -n "s/^[ &|(]*startsWith(github.event.head_commit.message, 'chore(release): \([^ ]*\) v').*/\1/p" "$wf" | sort | tr '\n' ' ') \
  || { echo "cannot read $wf" >&2; exit 2; }
got=${got% }
[ "$got" = "$want" ] || { echo "$wf release-commit conditions name $got, the lock's set is $want"; rc=1; }

# GitHub collapses a `linguist-generated` path in a PR diff, so each derived
# copy is marked by its own line, and a vendored skill, which has no second
# copy, keeps its diff visible. Git resolves the attribute for every file of the
# copy, so a line a later one undoes, or one narrower than the copy, counts as
# no line. GitHub reads only the committed files, so git runs against an empty
# repository with this tree as its work tree: `.git/info/attributes`, a user's
# own attributes file and the system one are left out.
if [ -e .gitattributes ] && [ ! -r .gitattributes ]; then echo 'cannot read .gitattributes' >&2; exit 2; fi
bare=$(mktemp -d) && trap 'rm -rf "$bare"' EXIT && git init -q --bare "$bare" \
  || { echo 'cannot create a scratch repository' >&2; exit 2; }
# Prints the distinct values the attribute takes over .claude/skills/<s>/.
attrs() {
  { echo ".claude/skills/$1/SKILL.md"; [ ! -d ".claude/skills/$1" ] || find ".claude/skills/$1" -type f; } \
    | GIT_DIR=$bare GIT_WORK_TREE=. GIT_ATTR_NOSYSTEM=1 \
      git -c core.attributesFile=/dev/null check-attr --stdin linguist-generated \
    | sed 's/.*: linguist-generated: //' | sort -u
}
for s in $skills; do
  v=$(attrs "$s") || { echo 'cannot run git check-attr' >&2; exit 2; }
  [ "$v" = set ] || { echo "missing .gitattributes line: .claude/skills/$s/** linguist-generated"; rc=1; }
done
vendored=$(jq -r '.skills | to_entries[] | select(.value.source != ".") | .key' skills-lock.json | sort) \
  || { echo 'cannot parse skills-lock.json' >&2; exit 2; }
for s in $vendored; do
  v=$(attrs "$s") || { echo 'cannot run git check-attr' >&2; exit 2; }
  ! grep -qx set <<<"$v" || { echo ".gitattributes marks .claude/skills/$s/** linguist-generated, which is no source \".\" skill's derived copy"; rc=1; }
done

# The profile schema number across its three files: scripts/profile-schema-check.sh.
"$here/profile-schema-check.sh" . || rc=1
# Every pinned ref a skill states against the lock's: scripts/pin-check.sh.
"$here/pin-check.sh" . || rc=1
# The lock's format and every `npx skills` line's CLI version: scripts/skills-cli-check.sh.
"$here/skills-cli-check.sh" . || rc=1
exit $rc
