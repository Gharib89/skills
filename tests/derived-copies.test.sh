#!/usr/bin/env bash
# scripts/derived-copies-check.sh: the lock's `source: "."` entries are the set
# of skills this repo writes, and every other place that names the set agrees
# with it. Each case builds an agreeing tree at the real relative paths under a
# fresh root and breaks one place, so a failure names the drift under test.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

fixture=$(mktemp -d); trap 'rm -rf "$fixture"' EXIT

# <case>: a tree writing `ship-run` and `setup-skills`, with `tdd` vendored. Each
# file is the least the check and its two sub-checks read.
tree() {
  local d="$fixture/$1" s; rm -rf "$d"
  mkdir -p "$d/.github/workflows" "$d/.release" "$d/.claude/skills/tdd" || return 1
  jq -n --arg h "$(printf 'f%.0s' {1..64})" '{version: 2, skills: {
    "ship-run": {source: ".", sourceType: "local", computedHash: $h},
    "setup-skills": {source: ".", sourceType: "local", computedHash: $h},
    tdd: {source: "o/r", ref: "'"$(printf 'a%.0s' {1..40})"'", sourceType: "github", computedHash: $h}}}' > "$d/skills-lock.json"
  mkdir -p "$d/skills/ship-run" "$d/skills/setup-skills"
  printf -- '---\nname: ship-run\nmetadata:\n  profile-schema: 3\n---\n\n# ship-run\n' > "$d/skills/ship-run/SKILL.md"
  printf -- '---\nname: setup-skills\n---\n\n# setup-skills\n' > "$d/skills/setup-skills/SKILL.md"
  printf 'Schema: 3\n' > "$d/skills/setup-skills/ship-profile.md"
  printf '## Schema 3\n' > "$d/skills/setup-skills/profile-schema.md"
  for s in ship-run setup-skills; do
    cp -R "$d/skills/$s" "$d/.claude/skills/$s"
    printf 'commit_message = "chore(release): %s v{version}"\n' "$s" > "$d/.release/$s.toml"
    printf '.claude/skills/%s/** linguist-generated\n' "$s" >> "$d/.gitattributes"
  done
  cat > "$d/.github/workflows/semantic-release.yml" <<'EOF'
jobs:
  release:
    if: >-
      ${{ !(github.event.head_commit.author.name == 'github-actions[bot]'
      && (startsWith(github.event.head_commit.message, 'chore(release): ship-run v')
      || startsWith(github.event.head_commit.message, 'chore(release): setup-skills v'))) }}
    env:
      SKILLS: ship-run setup-skills
EOF
  printf '%s' "$d"
}
rc_of()  { bash scripts/derived-copies-check.sh "$1" >/dev/null 2>&1; printf '%s' "$?"; }
out_of() { bash scripts/derived-copies-check.sh "$1" 2>/dev/null; }
wf=.github/workflows/semantic-release.yml

check_rc "the current tree agrees" 0 "$(rc_of .)"
check_rc "a tree whose places agree with the lock passes, its vendored entry ignored" 0 "$(rc_of "$(tree agree)")"

d=$(tree nocopy); rm -rf "$d/.claude/skills/setup-skills"
check "a source-. skill with no derived copy fails" \
  "missing derived copy: .claude/skills/setup-skills" "$(out_of "$d")"

d=$(tree list); sed -i.bak 's/SKILLS: ship-run setup-skills/SKILLS: ship-run/' "$d/$wf"
check "a workflow SKILLS list missing a skill fails" \
  "$wf SKILLS names ship-run, the lock's set is setup-skills ship-run" "$(out_of "$d")"

d=$(tree cond); sed -i.bak "/setup-skills v'/d; s/ship-run v')\$/ship-run v'))) }}/" "$d/$wf"
check "a release condition missing a skill fails" \
  "$wf release-commit conditions name ship-run, the lock's set is setup-skills ship-run" "$(out_of "$d")"

# A subject quoted in a comment or a SKILLS line under a comment marker is not
# the condition or the list the release job reads.
d=$(tree decoy); sed -i.bak "/setup-skills v'/d; s/ship-run v')\$/ship-run v'))) }}/" "$d/$wf"
printf "      # 'chore(release): setup-skills v'\n      # SKILLS: ship-run setup-skills\n" >> "$d/$wf"
sed -i.bak 's/SKILLS: ship-run setup-skills$/SKILLS: ship-run/' "$d/$wf"
check "a decoy subject or list in a comment does not satisfy the check" \
  "$wf SKILLS names ship-run, the lock's set is setup-skills ship-run
$wf release-commit conditions name ship-run, the lock's set is setup-skills ship-run" "$(out_of "$d")"

d=$(tree norelease); rm "$d/.release/setup-skills.toml"
check "a source-. skill with no release configuration fails" \
  "missing release configuration: .release/setup-skills.toml" "$(out_of "$d")"

# Its derived copy goes too, so the only difference left is the missing source.
d=$(tree nosource); rm -rf "$d/skills/setup-skills" "$d/.claude/skills/setup-skills"
check "a source-. lock entry with no skills/<name>/ fails on stdout" \
  "missing source: skills/setup-skills" "$(out_of "$d")"

d=$(tree unlocked); mkdir -p "$d/skills/new" "$d/.claude/skills/new"
check "a skills/<name>/ the lock does not record as source . fails" \
  "skills/new is not a source \".\" entry in skills-lock.json; add --skill new to the refresh line and run it" "$(out_of "$d")"

d=$(tree nogenerated); sed -i.bak '/setup-skills/d' "$d/.gitattributes"
check "a source-. skill with no linguist-generated line fails" \
  "missing .gitattributes line: .claude/skills/setup-skills/** linguist-generated" "$(out_of "$d")"

d=$(tree vendoredgenerated); printf '.claude/skills/tdd/** linguist-generated\n' >> "$d/.gitattributes"
check "a linguist-generated line naming a vendored skill fails" \
  ".gitattributes marks .claude/skills/tdd/** linguist-generated, which is no source \".\" skill's derived copy" "$(out_of "$d")"

# Git resolves the attribute, so a line that names it but is undone by a later
# line, or set false on its own, leaves the copy uncollapsed and fails.
d=$(tree negated); printf '.claude/skills/setup-skills/** -linguist-generated\n' >> "$d/.gitattributes"
check "a later line unsetting a source-. skill's attribute fails" \
  "missing .gitattributes line: .claude/skills/setup-skills/** linguist-generated" "$(out_of "$d")"

d=$(tree setfalse); sed -i.bak 's|^\(.claude/skills/setup-skills/\*\* linguist-generated\)$|\1 linguist-generated=false|' "$d/.gitattributes"
check "a line setting a source-. skill's attribute false fails" \
  "missing .gitattributes line: .claude/skills/setup-skills/** linguist-generated" "$(out_of "$d")"

d=$(tree commented); sed -i.bak 's|^.claude/skills/setup-skills/|# &|' "$d/.gitattributes"
check "a commented-out line fails" \
  "missing .gitattributes line: .claude/skills/setup-skills/** linguist-generated" "$(out_of "$d")"

d=$(tree indented); sed -i.bak 's|^.claude/skills/setup-skills/|  &|' "$d/.gitattributes"
check_rc "an indented line passes, as git reads it" 0 "$(rc_of "$d")"

# The attribute must hold for every file of the copy, not only its SKILL.md.
d=$(tree narrow); sed -i.bak 's|^.claude/skills/setup-skills/\*\*|.claude/skills/setup-skills/SKILL.md|' "$d/.gitattributes"
check "a line marking only a source-. skill's SKILL.md fails" \
  "missing .gitattributes line: .claude/skills/setup-skills/** linguist-generated" "$(out_of "$d")"

d=$(tree nested); printf '.claude/skills/setup-skills/ship-profile.md -linguist-generated\n' >> "$d/.gitattributes"
check "a later line unmarking one file of a derived copy fails" \
  "missing .gitattributes line: .claude/skills/setup-skills/** linguist-generated" "$(out_of "$d")"

d=$(tree vendoredfile); printf -- '---\nname: tdd\n---\n' > "$d/.claude/skills/tdd/SKILL.md"
mkdir -p "$d/.claude/skills/tdd/ref"; printf 'x\n' > "$d/.claude/skills/tdd/ref/a.md"
printf '.claude/skills/tdd/ref/** linguist-generated\n' >> "$d/.gitattributes"
check "a line marking one file of a vendored skill fails" \
  ".gitattributes marks .claude/skills/tdd/** linguist-generated, which is no source \".\" skill's derived copy" "$(out_of "$d")"

# GitHub renders the committed .gitattributes alone, so a local-only rule counts as none.
d=$(tree localonly); sed -i.bak '/setup-skills/d' "$d/.gitattributes"
git -C "$d" init -q; printf '.claude/skills/setup-skills/** linguist-generated\n' > "$d/.git/info/attributes"
check "a line kept only in .git/info/attributes fails" \
  "missing .gitattributes line: .claude/skills/setup-skills/** linguist-generated" "$(out_of "$d")"

d=$(tree globbed); printf '.claude/skills/** linguist-generated\n' >> "$d/.gitattributes"
check "a glob that also marks a vendored skill fails" \
  ".gitattributes marks .claude/skills/tdd/** linguist-generated, which is no source \".\" skill's derived copy" "$(out_of "$d")"

d=$(tree noattributes); rm "$d/.gitattributes"
check "no .gitattributes fails for every source-. skill" \
  "missing .gitattributes line: .claude/skills/setup-skills/** linguist-generated
missing .gitattributes line: .claude/skills/ship-run/** linguist-generated" "$(out_of "$d")"

# A workflow the check cannot read is tooling, not a list that disagrees. Root
# reads a mode-000 file, so the case only runs where the mode bits bind.
if [ "$(id -u)" -ne 0 ]; then
  d=$(tree unreadable); chmod 000 "$d/$wf"
  check_rc "an unreadable release workflow is tooling" 2 "$(rc_of "$d")"
  chmod 644 "$d/$wf"
else
  skipped "an unreadable release workflow is tooling"
fi
if [ "$(id -u)" -ne 0 ]; then
  d=$(tree unreadableattributes); chmod 000 "$d/.gitattributes"
  check_rc "an unreadable .gitattributes is tooling" 2 "$(rc_of "$d")"
  chmod 644 "$d/.gitattributes"
else
  skipped "an unreadable .gitattributes is tooling"
fi

# A top-level script under scripts/ is an entry point a skill's prose calls
# directly; a sourced helper (lib/, a *.d/ folder, _lib.sh) needs no bit (#1635).
d=$(tree noexec)
for c in skills .claude/skills; do
  mkdir -p "$d/$c/ship-run/scripts/lib"
  printf '#!/usr/bin/env bash\n' > "$d/$c/ship-run/scripts/entry.sh"
  printf '#!/usr/bin/env bash\n' > "$d/$c/ship-run/scripts/_lib.sh"
  printf '#!/usr/bin/env bash\n' > "$d/$c/ship-run/scripts/lib/core.sh"
  chmod 644 "$d/$c/ship-run/scripts/entry.sh"
done
check "a top-level skill script without its exec bit fails, a sourced helper passes" \
  "not executable: skills/ship-run/scripts/entry.sh, which the skill calls directly: chmod +x it in both trees" "$(out_of "$d")"
check_rc "a top-level skill script without its exec bit exits 1" 1 "$(rc_of "$d")"

d="$fixture/nolock"; mkdir -p "$d"
check_rc "a tree with no lock is tooling" 2 "$(rc_of "$d")"

finish
