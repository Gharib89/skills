#!/usr/bin/env bash
# read-pr's `outline_missing`: the changed paths the PR body's `## Change
# outline` section does not mention. Driven over the Host fake
# (tests/host-fake.sh) in a throwaway repo with a base branch and a PR branch, so
# the three-dot diff is a real one. A path is mentioned by its full path or its
# basename when no other changed path shares it; a derived copy under
# .claude/skills/ mirrors its source, so the source's mention covers it;
# lockfiles and changelogs are never expected.
# Off the PR's own branch the paths cannot be known, and the field is null.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

mech=$PWD/skills/ship-run/scripts/read-pr.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo; export SHIP_FAKE=$work/fake
mkdir -p "$SHIP_FAKE"
g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }
{
  g init -q "$repo"
  git -C "$repo" remote add origin https://github.com/owner/repo.git
  g -C "$repo" commit -q --allow-empty -m init
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  g -C "$repo" checkout -q -b fix/thing-1
  mkdir -p "$repo/skills/ship-run/scripts" "$repo/.claude/skills/ship-run/scripts" "$repo/docs"
  for f in skills/ship-run/scripts/a.sh .claude/skills/ship-run/scripts/a.sh skills/ship-run/scripts/b.sh docs/n.md skills-lock.json skills/ship-run/CHANGELOG.md; do
    echo x > "$repo/$f"
  done
  g -C "$repo" add -A && g -C "$repo" commit -q -m change
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }
export SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh

# No network: an unresolved base would otherwise ask the fake origin for its HEAD.
run()   { ( cd "$repo" && GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0 bash "$mech" 7 ); }
reset() { rm -f "$SHIP_FAKE"/*; }
pr_body() { # <body> [<head_ref>]
  jq -n --arg b "$1" --arg h "${2:-fix/thing-1}" \
    '{number:7,url:"u",title:"t",body:$b,head_sha:"d",head_ref:$h,base_ref:"main",draft:false,state:"open",mergeable:"clean"}' \
    > "$SHIP_FAKE/host_pr_get.1.json"
}
missing() { run | jq -c .outline_missing; }

all=$'## Why the change\nx\n\n## Change outline\n\n```diff\n+ skills/ship-run/scripts/a.sh\n+ b.sh\n```\n- docs/n.md\n\n## Special things to note\nnone\n'
reset; pr_body "$all"
check "every changed path mentioned leaves nothing missing" '[]' "$(missing)"

reset; pr_body "${all/- docs\/n.md/- nothing else}"
check "a path the section does not mention is listed" '["docs/n.md"]' "$(missing)"

reset; pr_body "${all/b.sh/c.sh}"
check "a basename that differs is not a mention" '["skills/ship-run/scripts/b.sh"]' "$(missing)"

reset; pr_body "${all/skills\/ship-run\/scripts\/a.sh/a.sh}"
check "a basename alone is a mention, and covers the derived copy beside its source" '[]' "$(missing)"

reset; pr_body $'## Change outline\nonly skills/ship-run/scripts/a.sh, b.sh and docs/n.md\n'
check "the source's mention covers its .claude/skills derived copy" '[]' "$(missing)"

reset; pr_body $'## Change outline\nb.sh and docs/n.md\n'
out=$(missing)
check "a source and its derived copy, both unmentioned, are both listed" \
  '[".claude/skills/ship-run/scripts/a.sh","skills/ship-run/scripts/a.sh"]' "$out"

reset; pr_body $'## Why the change\nskills-lock.json CHANGELOG.md a.sh b.sh n.md\n'
check "a body with no Change outline heading misses every expected path" \
  '[".claude/skills/ship-run/scripts/a.sh","docs/n.md","skills/ship-run/scripts/a.sh","skills/ship-run/scripts/b.sh"]' "$(missing)"

reset; pr_body $'## Special things to note\n## Change outline\n## Why the change\na.sh b.sh n.md\n'
check "text outside the outline section is no mention" \
  '[".claude/skills/ship-run/scripts/a.sh","docs/n.md","skills/ship-run/scripts/a.sh","skills/ship-run/scripts/b.sh"]' "$(missing)"

reset; pr_body $'```\n## Change outline\n```\na.sh b.sh n.md\n'
check "a heading inside a fence is no section" \
  '[".claude/skills/ship-run/scripts/a.sh","docs/n.md","skills/ship-run/scripts/a.sh","skills/ship-run/scripts/b.sh"]' "$(missing)"

reset; pr_body "$all" some/other-branch
check "off the PR's own branch the paths are not known" 'null' "$(missing)"
check "and the rest of the answer still stands" '["Why the change","Change outline","Special things to note"]' \
  "$(run | jq -c .headings)"

# An unresolved base leaves the field null: origin/HEAD is read as it is, and the
# origin is never asked to refresh it.
shim=$work/shim; mkdir -p "$shim"
printf '#!/bin/sh\ncase "$*" in *set-head*) echo "$*" >> %s/set-head.log ;; esac\nexec %s "$@"\n' "$work" "$(command -v git)" > "$shim/git"
chmod +x "$shim/git"
git -C "$repo" symbolic-ref --delete refs/remotes/origin/HEAD
reset; pr_body "$all"
check "with no origin/HEAD the paths are not known" 'null' "$(PATH=$shim:$PATH missing)"
check "and the origin is never asked to refresh its HEAD" "" "$(cat "$work/set-head.log" 2>/dev/null)"
git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main

# A grep that fails while matching a mention is no verdict that the path is
# unmentioned: the paths are not known, null.
printf '#!/bin/sh\ncase "$*" in *A-Za-z0-9_./-*) exit 2 ;; esac\nexec %s "$@"\n' "$(command -v grep)" > "$shim/grep"
chmod +x "$shim/grep"
reset; pr_body "$all"
check "a grep that fails while matching leaves the paths unknown" 'null' "$(PATH=$shim:$PATH missing)"
rm "$shim/grep"

# BSD awk refuses a newline in a `-v` value (#1638): the basename matcher must
# pass the skill folders another way, so a basename mention still counts.
real_awk=$(command -v awk)
cat > "$shim/awk" <<STUB
#!/bin/sh
prev=
for a in "\$@"; do
  case \$prev in -v) case \$a in *'
'*) echo "awk: newline in string \$a" >&2; exit 2 ;; esac ;; esac
  prev=\$a
done
exec $real_awk "\$@"
STUB
chmod +x "$shim/awk"
reset; pr_body "$all"
check "an awk that refuses a newline in a -v value still counts a basename mention" '[]' "$(PATH=$shim:$PATH missing)"

# An awk that fails while counting a basename is no verdict that the path is
# unmentioned: the paths are not known, null.
printf '#!/bin/sh\ncase "$*" in *"nd = split"*) exit 2 ;; esac\nexec %s "$@"\n' "$real_awk" > "$shim/awk"
reset; pr_body "$all"
check "an awk that fails while counting a basename leaves the paths unknown" 'null' "$(PATH=$shim:$PATH missing)"
rm "$shim/awk"

# A mention is the whole path or a basename that names one changed file, bounded
# the way ship_paths_cited bounds a path, so a longer token or a shared name does
# not cover a file it is not.
g -C "$repo" checkout -q -b fix/names-1
mkdir -p "$repo/tests" "$repo/skills/x" "$repo/skills/y" "$repo/.claude/skills/x"
for f in skills/ship-run/scripts/_lib.sh tests/lib.sh skills/x/SKILL.md skills/y/SKILL.md .claude/skills/x/SKILL.md; do
  echo y > "$repo/$f"
done
g -C "$repo" add -A && g -C "$repo" commit -q -m names >/dev/null 2>&1
names=$'## Change outline\n'
# These mentions cover the files the earlier fixture commit changed.
names_base="a.sh b.sh docs/n.md"$'\n'

reset; pr_body "$names$names_base"$'`_lib.sh` skills/x/SKILL.md skills/y/SKILL.md\n' fix/names-1
check "a _lib.sh mention does not cover tests/lib.sh (a partial token)" '["tests/lib.sh"]' "$(missing)"

reset; pr_body "$names$names_base"$'_lib.sh tests/lib.sh SKILL.md\n' fix/names-1
check "a bare SKILL.md covers neither of two changed SKILL.md files" \
  '[".claude/skills/x/SKILL.md","skills/x/SKILL.md","skills/y/SKILL.md"]' "$(missing)"

reset; pr_body "$names$names_base"$'_lib.sh tests/lib.sh skills/y/SKILL.md\n' fix/names-1
check "a full path covers only that SKILL.md" \
  '[".claude/skills/x/SKILL.md","skills/x/SKILL.md"]' "$(missing)"

reset; pr_body "$names$names_base"$'_lib.sh tests/lib.sh skills/y/SKILL.md skills/x/SKILL.md\n' fix/names-1
check "a source's full path covers its derived copy" '[]' "$(missing)"

reset; pr_body "$names$names_base"$'`_lib.sh`, `tests/lib.sh`, `skills/x/SKILL.md` and `skills/y/SKILL.md`.\n' fix/names-1
check "paths in code spans and before a closing period still count" '[]' "$(missing)"

reset; pr_body "$names$names_base"$'x_lib.sh tests/lib.sh skills/x/SKILL.md skills/y/SKILL.md\n' fix/names-1
check "a longer token that ends in the basename is no mention" '["skills/ship-run/scripts/_lib.sh"]' "$(missing)"
g -C "$repo" checkout -q fix/thing-1

# A vendored skill (a lock entry whose source is not `.`) has no source twin,
# so its folder, `.claude/skills/<name>/`, covers every changed file under it;
# a skill this repo writes still owes its source files by name (#1045).
g -C "$repo" checkout -q -b fix/vendored-1
mkdir -p "$repo/.claude/skills/vend/refs" "$repo/.claude/skills/own" "$repo/skills/own"
for f in .claude/skills/vend/SKILL.md .claude/skills/vend/refs/guide.md .claude/skills/own/own.md skills/own/own.md; do
  echo v > "$repo/$f"
done
printf '%s\n' '{"version":1,"skills":{"vend":{"source":"owner/up"},"own":{"source":"."}}}' > "$repo/skills-lock.json"
g -C "$repo" add -A && g -C "$repo" commit -q -m vendored >/dev/null 2>&1
vend=$'## Change outline\n'"$names_base"
reset; pr_body "$vend"$'- `.claude/skills/vend/`: refreshed\n- skills/own/own.md\n' fix/vendored-1
check "a vendored skill's folder covers the files under it" '[]' "$(missing)"
reset; pr_body "$vend"$'- `.claude/skills/vend/` and `.claude/skills/own/`\n' fix/vendored-1
check "a skill this repo writes is not covered by its folder" '[".claude/skills/own/own.md","skills/own/own.md"]' "$(missing)"
reset; pr_body "$vend"$'- `.claude/skills/ven/` and skills/own/own.md\n' fix/vendored-1
check "a shorter folder name covers nothing" '[".claude/skills/vend/SKILL.md",".claude/skills/vend/refs/guide.md"]' "$(missing)"
printf '%s\n' '{"version":1,"skills":{"own":{"source":"."}}}' > "$repo/skills-lock.json"
reset; pr_body "$vend"$'- `.claude/skills/vend/` and skills/own/own.md\n' fix/vendored-1
check "a folder the lock does not list covers nothing" '[".claude/skills/vend/SKILL.md",".claude/skills/vend/refs/guide.md"]' "$(missing)"
echo 'not json' > "$repo/skills-lock.json"
reset; pr_body "$vend"$'- `.claude/skills/vend/` and skills/own/own.md\n' fix/vendored-1
check "a lock that is not JSON leaves the paths unknown" 'null' "$(missing)"
: > "$repo/skills-lock.json"
reset; pr_body "$vend"$'- `.claude/skills/vend/` and skills/own/own.md\n' fix/vendored-1
check "an empty lock leaves the paths unknown" 'null' "$(missing)"
git -C "$repo" checkout -q -- skills-lock.json
g -C "$repo" checkout -q fix/thing-1

# Codex's skill folder holds derived copies too (the runtime map, #1507): a
# source's mention covers its copy in every runtime's folder, by path or basename.
g -C "$repo" checkout -q -b fix/codex-copy-1
mkdir -p "$repo/.agents/skills/ship-run/scripts"
echo x > "$repo/.agents/skills/ship-run/scripts/a.sh"
g -C "$repo" add -A && g -C "$repo" commit -q -m codex >/dev/null 2>&1
reset; pr_body $'## Change outline\nonly skills/ship-run/scripts/a.sh, b.sh and docs/n.md\n' fix/codex-copy-1
check "the source's mention covers its copies in both runtimes' folders" '[]' "$(missing)"
reset; pr_body $'## Change outline\na.sh b.sh docs/n.md\n' fix/codex-copy-1
check "a basename covers its source and both copies" '[]' "$(missing)"
g -C "$repo" checkout -q fix/thing-1

# A changed screenshot baseline that a profile `Baselines:` glob matches is
# shown in `## Screenshots`, so the outline owes it no mention (#1630); a path
# the globs do not match is still owed.
g -C "$repo" checkout -q -b fix/baselines-1
mkdir -p "$repo/e2e/shell.spec.ts-snapshots"
echo b > "$repo/e2e/shell.spec.ts-snapshots/sign-in.png"
echo b > "$repo/e2e/x.ts"
g -C "$repo" add -A && g -C "$repo" commit -q -m baselines >/dev/null 2>&1
base_body=$'## Change outline\na.sh b.sh docs/n.md\n'
reset; pr_body "$base_body" fix/baselines-1
check "with no profile, a changed baseline is owed a mention" \
  '["e2e/shell.spec.ts-snapshots/sign-in.png","e2e/x.ts"]' "$(missing)"
mkdir -p "$repo/docs/agents"
printf '## Verification\n\n### web\n\nScreenshots: the screens.\nBaselines: e2e/**/*-snapshots/**/*.png, nothing/*.png\n' > "$repo/docs/agents/ship.md"
reset; pr_body "$base_body" fix/baselines-1
check "a path a Baselines: glob matches is not owed; an unmatched one still is" '["e2e/x.ts"]' "$(missing)"
rm -r "$repo/docs/agents"
g -C "$repo" checkout -q fix/thing-1

g -C "$repo" checkout -q main
reset; pr_body "$all"
check "a checkout on another branch is null, not a diff against nothing" 'null' "$(missing)"
g -C "$repo" checkout -q fix/thing-1

git -C "$repo" update-ref -d refs/remotes/origin/HEAD
reset; pr_body "$all"
check "an unresolvable base is null" 'null' "$(missing)"

finish
