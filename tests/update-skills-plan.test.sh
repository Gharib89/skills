#!/usr/bin/env bash
# update-skills' plan mechanic, driven end to end over fixture consumer
# checkouts: a throwaway git repo whose HEAD commit is the tree before the
# refresh and whose working tree is the tree after it, with the upstream heads
# an injected file. No call in this file reaches a host or the network.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

plan=skills/update-skills/scripts/plan.sh
usage='usage: plan <checkout> <heads-file> [--old <ref>]'
A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
C=cccccccccccccccccccccccccccccccccccccccc; D=dddddddddddddddddddddddddddddddddddddddd

tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT

# --help and the malformed calls: the usage line, exit 0 and exit 2.
out=$(bash "$plan" --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage" "$usage" "$(sed -n 1p <<<"$out")"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
check "--help writes nothing on stderr" "" "$(cat "$tmp/err")"
out=$(bash "$plan" 2>/dev/null); rc=$?
check "a bare call answers its usage line" "$usage" "$(jq -r .error <<<"$out")"
check_rc "a bare call exits 2" 2 "$rc"
out=$(bash "$plan" --x --x 2>/dev/null); rc=$?
check "a leading-dash positional answers its usage line" "$usage" "$(jq -r .error <<<"$out")"
check_rc "a leading-dash positional exits 2" 2 "$rc"

# <dir> <skill> <version> [<composes>]: a derived copy's SKILL.md.
skill() {
  mkdir -p "$1/.claude/skills/$2"
  { echo ---; echo "name: $2"; echo metadata:; echo "  version: $3"
    [ -z "${4:-}" ] || echo "  composes: $4"; echo ---; echo "# $2"
  } > "$1/.claude/skills/$2/SKILL.md"
}
# <dir> <json>: skills-lock.json from a {skill: {source, ref?}} object.
lock() { jq '{version: 1, skills: .}' <<<"$2" > "$1/skills-lock.json"; }

# The tree before the refresh, committed: ship 1.0.0 composing tdd (installed
# at its pin) and code-review (installed with no ref), setup-skills composing
# triage, and one other skill at a recorded ref.
repo=$tmp/repo
mkdir -p "$repo" && git -C "$repo" init -q && git -C "$repo" config user.email t@t && git -C "$repo" config user.name t
skill "$repo" ship-run 1.0.0 "o/r#$A:tdd o/r#$A:code-review"
skill "$repo" setup-skills 2.0.0 "o/r#$A:triage"
mkdir -p "$repo/.claude/skills/setup-skills/reviewers"
for f in pull_request_template.md local-gate.sh coding-standards.md dimension-labels.md issue-tracker-ado.md ship-block.md reviewers/github-claude-review.md; do
  echo "old $f" > "$repo/.claude/skills/setup-skills/$f"
done
lock "$repo" '{"ship-run": {"source": "Gharib89/skills"}, "setup-skills": {"source": "gharib89/skills"},
  "tdd": {"source": "o/r", "ref": "'$A'"}, "code-review": {"source": "o/r"}, "triage": {"source": "o/r", "ref": "'$A'"},
  "grilling": {"source": "o/r", "ref": "'$A'"}, "research": {"source": "o/r", "ref": "'$A'"}}'
git -C "$repo" add -A && git -C "$repo" commit -qm old

# The refresh: ship moves to 1.1.0 and its pins to B; setup-skills' own SKILL.md
# changes, and so does exactly one template file. setup-skills now also names
# tdd, at a pin ship's first entry overrides, and grilling unpinned, which is
# no composes entry. The installs have begun, so the working-tree lock already
# records tdd at B and grilling at D: the old refs come from the old tree.
skill "$repo" ship-run 1.1.0 "o/r#$B:tdd o/r#$B:code-review"
skill "$repo" setup-skills 2.0.1 "o/r#$A:triage o/r#$C:tdd o/r:grilling"
echo "new" > "$repo/.claude/skills/setup-skills/pull_request_template.md"
# ship's retired terms: one row below the refresh's range, one on each
# boundary, one inside it and one above it.
cat > "$repo/.claude/skills/ship-run/retired-terms.md" <<'EOF'
# Retired terms

| Version | Term | Replacement |
|---|---|---|
| 0.9.0 | below | x |
| 1.0.0 | old-boundary | x |
| 1.0.10 | inside | inner words |
| 1.1.0 | new-boundary | None. |
| 1.2.0 | above | x |
EOF
jq --arg b "$B" --arg d "$D" '.skills.tdd.ref = $b | .skills.grilling.ref = $d' "$repo/skills-lock.json" > "$tmp/l" && mv "$tmp/l" "$repo/skills-lock.json"

# Upstream: tdd's folder has moved past B, code-review's has not; triage has no
# head reported; grilling has an update and research does not.
echo '{"heads": {"tdd": "'$C'", "code-review": "'$B'", "grilling": "'$D'", "research": "'$A'"}, "unreachable": []}' > "$tmp/heads.json"
out=$(bash "$plan" "$repo" "$tmp/heads.json"); rc=$?
check_rc "a plan exits 0" 0 "$rc"
check "a consumer checkout is consumer mode" consumer "$(jq -r .mode <<<"$out")"

check "each source-repo skill carries its old and new version and its changelog" \
  '[{"skill":"setup-skills","old_version":"2.0.0","new_version":"2.0.1","changelog":".claude/skills/setup-skills/CHANGELOG.md"},{"skill":"ship-run","old_version":"1.0.0","new_version":"1.1.0","changelog":".claude/skills/ship-run/CHANGELOG.md"}]' \
  "$(jq -c .source_skills <<<"$out")"

check "every composed skill refreshes at its first composes pin, from the old tree's lock ref; an unpinned entry is none" \
  '[{"skill":"code-review","source":"o/r","pin":"'$B'","old_ref":null,"install":"npx skills@1.8.1 add o/r#'$B' --skill code-review --agent claude-code codex -y </dev/null"},{"skill":"tdd","source":"o/r","pin":"'$B'","old_ref":"'$A'","install":"npx skills@1.8.1 add o/r#'$B' --skill tdd --agent claude-code codex -y </dev/null"},{"skill":"triage","source":"o/r","pin":"'$A'","old_ref":"'$A'","install":"npx skills@1.8.1 add o/r#'$A' --skill triage --agent claude-code codex -y </dev/null"}]' \
  "$(jq -c .composed <<<"$out")"

check "a composed skill whose upstream head is past its pin is a drift row; one at its pin, or with no head, is not" \
  '[{"skill":"tdd","pin":"'$B'","head":"'$C'"}]' "$(jq -c .drift <<<"$out")"

check "an other skill whose head differs from its old ref is offered at the head; one at its head is not" \
  '[{"skill":"grilling","source":"o/r","old_ref":"'$A'","head":"'$D'","install":"npx skills@1.8.1 add o/r#'$D' --skill grilling --agent claude-code codex -y </dev/null"}]' \
  "$(jq -c .others <<<"$out")"

# Any source-repo skill's composes line pins, not only Ship's and setup-skills',
# and a skill gone at the upstream head is reported with no install line.
d=$tmp/pins
mkdir -p "$d" && git -C "$d" init -q && git -C "$d" config user.email t@t && git -C "$d" config user.name t
skill "$d" setup-project 1.0.0 "o/r#$A:setup-x"
lock "$d" '{"setup-project": {"source": "Gharib89/skills"}, "setup-x": {"source": "o/r", "ref": "'$A'"}, "gone": {"source": "o/r", "ref": "'$A'"}}'
git -C "$d" add -A && git -C "$d" commit -qm old
echo '{"heads": {"setup-x": "'$C'"}, "unreachable": [], "deleted": [{"skill": "gone", "head": "'$C'"}]}' > "$tmp/heads-pins.json"
out2=$(bash "$plan" "$d" "$tmp/heads-pins.json")
check "a skill setup-project pins is composed at its pin and never offered" '[["setup-x","'$A'"]] []' \
  "$(jq -r '"\([.composed[] | [.skill, .pin]] | tojson) \(.others | tojson)"' <<<"$out2")"
check "a skill deleted upstream is a deleted row with no install line" \
  '[{"skill":"gone","source":"o/r","old_ref":"'$A'","head":"'$C'"}]' "$(jq -c .deleted <<<"$out2")"

# The CLI's version 1 to 2 lock migration blanks the computedHash of every
# entry it did not just install. Each blank entry with a ref, outside the
# source repo and the composed set (step 4 re-installs those), is re-added at
# its own lock ref, so the refresh moves no version; one with no ref has no ref
# to re-add at and is left to `others`.
jq '.version = 2 | .skills |= with_entries(.value.computedHash = (if .key == "ship-run" or .key == "triage" or .key == "research" or .key == "code-review" then "" else "'"$(printf 'e%.0s' {1..64})"'" end))' \
  "$repo/skills-lock.json" > "$tmp/l" && cp "$repo/skills-lock.json" "$tmp/l.keep" && mv "$tmp/l" "$repo/skills-lock.json"
check "a blank-hash entry outside the source repo and the composed set is re-added at its lock ref" \
  '[{"skill":"research","source":"o/r","ref":"'$A'","install":"npx skills@1.8.1 add o/r#'$A' --skill research --agent claude-code codex -y </dev/null"}]' \
  "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -c .rehash)"
mv "$tmp/l.keep" "$repo/skills-lock.json"
check "a lock with every hash filled re-adds nothing" '[]' "$(jq -c .rehash <<<"$out")"

check "a changed template file names its setup-skills section; a changed SKILL.md alone names none" \
  '[{"section":"pr-template","template":"pull_request_template.md"}]' "$(jq -c .sections <<<"$out")"

check "a retired term is planned when its version is above the old version and at or below the new one" \
  '[{"skill":"ship-run","version":"1.0.10","term":"inside","replacement":"inner words"},{"skill":"ship-run","version":"1.1.0","term":"new-boundary","replacement":null}]' \
  "$(jq -c .retired <<<"$out")"

# An added file under reviewers/ is a change to that section's template, though
# git diff would not see an untracked file.
echo new > "$repo/.claude/skills/setup-skills/reviewers/extra.md"
check "a file added under reviewers/ names reviewer scaffolding" \
  '["pr-template","reviewer-scaffolding"]' "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -c '[.sections[].section]')"
rm "$repo/.claude/skills/setup-skills/reviewers/extra.md"

# The Ship block's template is a section of its own, unlike the SKILL.md it
# moved out of.
echo new > "$repo/.claude/skills/setup-skills/ship-block.md"
check "a changed Ship block template names the ship-block section" \
  '[{"section":"pr-template","template":"pull_request_template.md"},{"section":"ship-block","template":"ship-block.md"}]' \
  "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -c .sections)"
git -C "$repo" checkout -q -- .claude/skills/setup-skills/ship-block.md

# The two local gate templates feed different setup-skills items, and only the
# one the checkout uses is planned: setup-skills' one harness signal is
# docs/agents/harness.md. The cloud bootstrap feeds an item of its own.
setup=$repo/.claude/skills/setup-skills
gate_rows() { bash "$plan" "$repo" "$tmp/heads.json" | jq -c '[.sections[] | select(.section | test("^local-gate"))]'; }
echo new > "$setup/local-gate-harness.sh"
check "a moved harness gate without harness.md plans no local gate row" '[]' "$(gate_rows)"
mkdir -p "$repo/docs/agents" && : > "$repo/docs/agents/harness.md"
check "a moved harness gate with harness.md names local-gate-harness" \
  '[{"section":"local-gate-harness","template":"local-gate-harness.sh"}]' "$(gate_rows)"
rm "$setup/local-gate-harness.sh"
echo new > "$setup/local-gate.sh"
check "a moved self-contained gate with harness.md plans no local gate row" '[]' "$(gate_rows)"
rm "$repo/docs/agents/harness.md"
check "a moved self-contained gate without harness.md names local-gate" \
  '[{"section":"local-gate","template":"local-gate.sh"}]' "$(gate_rows)"
git -C "$repo" checkout -q -- .claude/skills/setup-skills/local-gate.sh
echo new > "$setup/cloud-ship-bootstrap.sh"
check "the bootstrap names cloud-bootstrap" \
  '[{"section":"pr-template","template":"pull_request_template.md"},{"section":"cloud-bootstrap","template":"cloud-ship-bootstrap.sh"}]' \
  "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -c .sections)"
rm "$setup/cloud-ship-bootstrap.sh"
# The Codex hook template is new to a checkout installed before it existed.
echo '{}' > "$setup/codex-hooks.json"
check "a new Codex hook template names codex-hook" \
  '[{"section":"pr-template","template":"pull_request_template.md"},{"section":"codex-hook","template":"codex-hooks.json"}]' \
  "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -c .sections)"
rm "$setup/codex-hooks.json"
# So is the Codex config template.
echo '[x]' > "$setup/codex-config.toml"
check "a new Codex config template names codex-config" \
  '[{"section":"pr-template","template":"pull_request_template.md"},{"section":"codex-config","template":"codex-config.toml"}]' \
  "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -c .sections)"
rm "$setup/codex-config.toml"

# With the templates reverted, setup-skills' SKILL.md is the one change left.
git -C "$repo" checkout -q -- .claude/skills/setup-skills/pull_request_template.md
check "a changed setup-skills SKILL.md alone re-runs no section" \
  '[]' "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -c .sections)"

# A source skill new to this checkout has no old version.
skill "$repo" update-skills 1.0.0
jq '.skills["update-skills"] = {source: "Gharib89/skills"}' "$repo/skills-lock.json" > "$tmp/l" && mv "$tmp/l" "$repo/skills-lock.json"
check "a source-repo skill the old tree lacks has a null old version" \
  'null 1.0.0' "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -r '.source_skills[] | select(.skill == "update-skills") | "\(.old_version) \(.new_version)"')"
printf '%s\n' '| Version | Term | Replacement |' '|---|---|---|' '| 1.0.0 | fresh | x |' > "$repo/.claude/skills/update-skills/retired-terms.md"
check "a source-repo skill the old tree lacks plans no retired rows" \
  '[]' "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -c '[.retired[] | select(.skill == "update-skills")]')"

# --old names the tree before the refresh when it is not HEAD.
git -C "$repo" add -A && git -C "$repo" commit -qm refreshed
check "--old reads the old tree at that ref" \
  '1.0.0' "$(bash "$plan" "$repo" "$tmp/heads.json" --old HEAD~1 | jq -r '.source_skills[] | select(.skill == "ship-run") | .old_version')"

# The source repo installs its own skills from `.`.
jq '.skills["ship-run"].source = "."' "$repo/skills-lock.json" > "$tmp/l" && mv "$tmp/l" "$repo/skills-lock.json"
check "a lock recording ship from . is source mode" source "$(bash "$plan" "$repo" "$tmp/heads.json" | jq -r .mode)"

# The renumber note carries no meaning to the plan: a refresh from a
# pre-renumber 5.2.1 to 0.11.4 reads 5.2.1 as it is, so no 0.x row is planned.
d=$tmp/crossing
mkdir -p "$d" && git -C "$d" init -q && git -C "$d" config user.email t@t && git -C "$d" config user.name t
skill "$d" ship-run 5.2.1; lock "$d" '{"ship-run": {"source": "Gharib89/skills"}}'
git -C "$d" add -A && git -C "$d" commit -qm old
skill "$d" ship-run 0.11.4; printf '%s\n' '**The renumber to 0.x.** Every entry below predates it.' > "$d/.claude/skills/ship-run/CHANGELOG.md"
printf '%s\n' '| Version | Term | Replacement |' '|---|---|---|' '| 0.9.0 | converged | x |' > "$d/.claude/skills/ship-run/retired-terms.md"
echo '{"heads": {}, "unreachable": []}' > "$tmp/heads0.json"
check "a refresh across the renumber reads the installed version as it is" \
  '[]' "$(bash "$plan" "$d" "$tmp/heads0.json" | jq -c '[.retired[].term]')"

# A refresh across Ship's rename reads the old version off the pre-rename
# `.claude/skills/ship/`, so the rows ship-run retired since it are planned.
d=$tmp/rename
mkdir -p "$d" && git -C "$d" init -q && git -C "$d" config user.email t@t && git -C "$d" config user.name t
skill "$d" ship 0.71.2; lock "$d" '{"ship": {"source": "Gharib89/skills"}}'
git -C "$d" add -A && git -C "$d" commit -qm old
rm -rf "$d/.claude/skills/ship"; skill "$d" ship-run 0.72.0; lock "$d" '{"ship-run": {"source": "Gharib89/skills"}}'
printf '%s\n' '| Version | Term | Replacement |' '|---|---|---|' '| 0.71.0 | old | x |' '| 0.72.0 | /ship | /ship-run |' > "$d/.claude/skills/ship-run/retired-terms.md"
check "a refresh across the rename reads ship's old version" \
  '0.71.2' "$(bash "$plan" "$d" "$tmp/heads0.json" | jq -r '.source_skills[] | select(.skill == "ship-run") | .old_version')"
check "and plans the rows retired since it" \
  '["/ship"]' "$(bash "$plan" "$d" "$tmp/heads0.json" | jq -c '[.retired[].term]')"

# A prerelease version compares by its release part, in the skill's version
# and in a row's, and a row with no replacement cell, or a lowercase none, has
# no replacement. An aligned separator row is no row.
skill "$repo" setup-skills 2.1.0-rc.1 "o/r#$A:triage"
printf '%s\n' '| Version | Term | Replacement |' '| :--- |:---:| ---: |' '| 2.0.5 | short-row |' '| 2.0.6 | lower | none |' '| 2.0.7-rc.1 | pre | x |' \
  > "$repo/.claude/skills/setup-skills/retired-terms.md"
out=$(bash "$plan" "$repo" "$tmp/heads.json"); rc=$?
check_rc "a prerelease version still plans" 0 "$rc"
check "a missing or lowercase none replacement is null" \
  '[{"skill":"setup-skills","version":"2.0.5","term":"short-row","replacement":null},{"skill":"setup-skills","version":"2.0.6","term":"lower","replacement":null},{"skill":"setup-skills","version":"2.0.7-rc.1","term":"pre","replacement":"x"}]' \
  "$(jq -c .retired <<<"$out")"
skill "$repo" setup-skills not-a-version "o/r#$A:triage"
out=$(bash "$plan" "$repo" "$tmp/heads.json" 2>/dev/null); rc=$?
check_rc "a version the retired range cannot compare exits 1" 1 "$rc"
check "a version the retired range cannot compare names the file" \
  "cannot read retired terms: $repo/.claude/skills/setup-skills/retired-terms.md" "$(jq -r .error <<<"$out")"
# A row whose version cell is no version fails the plan rather than vanish.
skill "$repo" setup-skills 2.1.0 "o/r#$A:triage"
echo '| 2.0 | typo | x |' >> "$repo/.claude/skills/setup-skills/retired-terms.md"
out=$(bash "$plan" "$repo" "$tmp/heads.json" 2>/dev/null); rc=$?
check_rc "a malformed version cell exits 1" 1 "$rc"

out=$(bash "$plan" "$repo" "$tmp/nope.json" 2>/dev/null); rc=$?
check_rc "an unreadable heads file exits 1" 1 "$rc"
check "an unreadable heads file names it" "cannot read heads: $tmp/nope.json" "$(jq -r .error <<<"$out")"

finish
