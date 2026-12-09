#!/usr/bin/env bash
# Cleanup must retain every unsaved file and local-only commit, plus its record.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
c=$PWD/skills/ship-run/scripts/cleanup.sh
r=$PWD/skills/ship-run/scripts/run-file.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
export XDG_STATE_HOME=$tmp/state
repo=$tmp/repo
git init -q -b main "$repo"
g() { git -C "$repo" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
printf 'base\n' > "$repo/tracked"
printf 'ignored*\n' > "$repo/.gitignore"
g add .; g commit -qm base
g update-ref refs/remotes/origin/main HEAD
mk() {
  wt=$tmp/wt-$1
  g worktree add -q "$wt" -b "fix/task-$1"
  rec=$(dirname "$(cd "$repo" && bash "$r" init "$1" | jq -r .scratch)")
}
kept() {
  out=$(cd "$repo" && bash "$c" "$1" 2>"$tmp/err"); rc=$?
  check_rc "$2 exits 1" 1 "$rc"
  check "$2 reports retained worktree and branch" 'false false' "$(jq -r '[.worktree_removed,.branch_deleted] | join(" ")' <<<"$out")"
  check "$2 says kept unsaved" unsaved "$(jq -r .kept <<<"$out")"
  check "$2 keeps all state" yes "$([ -d "$wt" ] && [ -f "$rec/ship-$1/run.md" ] && g show-ref --verify --quiet "refs/heads/fix/task-$1" && echo yes || echo no)"
  check "$2 names its path" yes "$(grep -qF "$(printf '%q' "$3")" "$tmp/err" && echo yes || echo no)"
}
mk 101; printf 'draft\n' > "$wt/untracked draft"; kept 101 untracked 'untracked draft'
mk 102; printf 'changed\n' > "$wt/tracked"; kept 102 modified tracked
mk 103; printf 'draft\n' > "$wt/ignored-draft"; kept 103 ignored ignored-draft
mk 104; printf 'staged\n' > "$wt/tracked"; git -C "$wt" add tracked; kept 104 staged tracked
mk 119; printf 'draft\n' > "$wt/intent"; git -C "$wt" add -N intent; kept 119 intent-to-add intent
mk 122; git -C "$wt" update-index --skip-worktree tracked
rm "$wt/tracked"; kept 122 manually-hidden-deletion tracked
mk 114; git -C "$wt" update-index --assume-unchanged tracked
printf 'hidden\n' > "$wt/tracked"; kept 114 assume-unchanged tracked
mk 115; git -C "$wt" update-index --skip-worktree tracked
printf 'hidden\n' > "$wt/tracked"; kept 115 skip-worktree tracked
mk 118; g config core.ignorestat true
printf 'hidden\n' > "$wt/tracked"; kept 118 ignorestat tracked
g config --unset core.ignorestat
mk 116; g tag fix/task-116 main
printf 'local\n' > "$wt/tag-shadowed"; git -C "$wt" add tag-shadowed
git -C "$wt" -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -qm local
kept 116 same-name-tag tag-shadowed
mk 105; printf 'local\n' > "$wt/local-commit"; git -C "$wt" add local-commit
git -C "$wt" -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -qm local
kept 105 unpushed local-commit

# A verified merge proof remains usable after the remote feature ref is gone.
g update-ref refs/ship/merged/fix/task-105 fix/task-105
out=$(cd "$repo" && bash "$c" 105 2>/dev/null); rc=$?
check_rc "merged-head proof permits clean squash cleanup" 0 "$rc"
check "successful cleanup removes its proof" no "$(g show-ref --verify --quiet refs/ship/merged/fix/task-105 && echo yes || echo no)"
mk 106
g update-ref refs/ship/merged/fix/task-106 fix/task-106
printf 'later\n' > "$wt/later"; git -C "$wt" add later
git -C "$wt" -c user.email=t@t -c user.name=t -c commit.gpgsign=false commit -qm later
kept 106 post-merge later

mk 107
out=$(cd "$repo" && bash "$c" 107 2>/dev/null); rc=$?
check_rc "a clean worktree is removed" 0 "$rc"
check "a removed worktree has no kept reason" null "$(jq -r .kept <<<"$out")"
check "clean cleanup removes worktree and record" no "$([ -e "$wt" ] || [ -e "$rec/ship-107" ] && echo yes || echo no)"

# Probe failures cannot be interpreted as empty output.
mk 108
realgit=$(command -v git)
mkdir "$tmp/bin"
printf '#!/bin/sh\n[ "$3" = ls-files ] && exit 1\nexec %s "$@"\n' "$realgit" > "$tmp/bin/git"
chmod +x "$tmp/bin/git"
out=$(cd "$repo" && PATH="$tmp/bin:$PATH" bash "$c" 108 2>"$tmp/err"); rc=$?
check_rc "an unreadable file probe keeps the worktree" 1 "$rc"
check "a failed probe says probe_failed" probe_failed "$(jq -r .kept <<<"$out")"
check "a failed probe keeps state and names the failure" yes "$([ -d "$wt" ] && [ -f "$rec/ship-108/run.md" ] && grep -q 'cannot read worktree files' "$tmp/err" && echo yes || echo no)"
mk 113
printf '#!/bin/sh\n[ "$3" = worktree ] && [ "$4" = remove ] && exit 1\nexec %s "$@"\n' "$realgit" > "$tmp/bin/git"
out=$(cd "$repo" && PATH="$tmp/bin:$PATH" bash "$c" 113 2>/dev/null); rc=$?
check_rc "failed removal keeps the record and branch" 1 "$rc"
check "failed removal keeps all state" yes "$([ -d "$wt" ] && [ -f "$rec/ship-113/run.md" ] && g show-ref --verify --quiet refs/heads/fix/task-113 && echo yes || echo no)"
mk 117
g update-ref refs/ship/merged/fix/task-117 refs/heads/fix/task-117
printf '#!/bin/sh\n[ "$3" = update-ref ] && [ "$4" = -d ] && exit 1\nexec %s "$@"\n' "$realgit" > "$tmp/bin/git"
out=$(cd "$repo" && PATH="$tmp/bin:$PATH" bash "$c" 117 2>"$tmp/err"); rc=$?
check_rc "a retained proof does not undo completed teardown" 0 "$rc"
check "branch deletion stays true when proof removal fails" true "$(jq -r .branch_deleted <<<"$out")"
check "the proof retention is reported" yes "$(grep -q 'proof retained' "$tmp/err" && echo yes || echo no)"
check "the failed proof removal leaves the proof" yes "$(g show-ref --verify --quiet refs/ship/merged/fix/task-117 && echo yes || echo no)"

mkdir -p "$repo/docs/agents"
printf '## Worktree\n\nCarry: ignored-secret, carry file\n' > "$repo/docs/agents/ship.md"
g add docs; g commit -qm profile; g update-ref refs/remotes/origin/main HEAD
mk 109
printf 'secret\n' > "$wt/ignored-secret"; printf 'carried\n' > "$wt/carry file"
out=$(cd "$repo" && bash "$c" 109 2>/dev/null); rc=$?
check_rc "only exact Carry files are disposable" 0 "$rc"
check "Carry-only worktree is removed" no "$([ -d "$wt" ] && echo yes || echo no)"
mk 110; printf 'keep\n' > "$wt/ignored-secret.extra"; kept 110 carry-near-miss ignored-secret.extra
mk 111; printf 'keep\n' > "$wt/line
break"; kept 111 newline-path $'line\nbreak'

mk 112; g update-ref -d refs/remotes/origin/main
out=$(cd "$repo" && bash "$c" 112 2>"$tmp/err"); rc=$?
check_rc "no publication proof keeps a clean worktree" 1 "$rc"
check "an unknown publication keeps state" yes "$([ -d "$wt" ] && [ -f "$rec/ship-112/run.md" ] && echo yes || echo no)"

g update-ref refs/remotes/origin/main HEAD
mkdir -p "$repo/a" "$repo/b"
printf 'a\n' > "$repo/a/x"; printf 'b\n' > "$repo/b/y"
g add a b; g commit -qm sparse; g update-ref refs/remotes/origin/main HEAD
mk 120
git -C "$wt" sparse-checkout set a
out=$(cd "$repo" && bash "$c" 120 2>"$tmp/err"); rc=$?
check_rc "a clean sparse worktree is removed" 0 "$rc"
check "the clean sparse worktree is gone" no "$([ -d "$wt" ] && echo yes || echo no)"

mk 121
odd=$tmp/$'wt\tplace'
g worktree move "$wt" "$odd"; wt=$odd
printf 'draft\n' > "$wt/draft"
out=$(cd "$repo" && bash "$c" 121 2>"$tmp/err"); rc=$?
check_rc "a tab worktree path cannot lose its record" 1 "$rc"
check "tab path keeps state" yes "$([ -d "$wt" ] && [ -f "$rec/ship-121/run.md" ] && g show-ref --verify --quiet refs/heads/fix/task-121 && echo yes || echo no)"
check "tab path refusal names its path" yes "$(grep -qF 'wt\tplace' <<<"$(jq -r .error <<<"$out")" && echo yes || echo no)"
g worktree move "$wt" "$tmp/normal-121"
mk 123
odd=$tmp/$'wt\nplace'
g worktree move "$wt" "$odd"; wt=$odd
printf 'draft\n' > "$wt/draft"
out=$(cd "$repo" && bash "$c" 123 2>"$tmp/err"); rc=$?
check_rc "a newline worktree path is refused" 1 "$rc"
check "newline path keeps state" yes "$([ -d "$wt" ] && [ -f "$rec/ship-123/run.md" ] && g show-ref --verify --quiet refs/heads/fix/task-123 && echo yes || echo no)"
g worktree move "$wt" "$tmp/normal-123"
mk 124
odd=$tmp/$'wt\nHEAD x'
g worktree move "$wt" "$odd"; wt=$odd
printf 'draft\n' > "$wt/draft"
out=$(cd "$repo" && bash "$c" 124 2>"$tmp/err"); rc=$?
check_rc "a field-imitating newline path is refused" 1 "$rc"
check "field-imitating path is refused for its path" yes "$(grep -q 'manual cleanup' <<<"$(jq -r .error <<<"$out")" && echo yes || echo no)"
check "field-imitating path keeps state" yes "$([ -d "$wt" ] && [ -f "$rec/ship-124/run.md" ] && g show-ref --verify --quiet refs/heads/fix/task-124 && echo yes || echo no)"
g worktree move "$wt" "$tmp/normal-124" # leave no odd path registered for the cases below
# Disposable: ignored output matching a profile pattern is discarded, nothing else.
printf 'ignored*\nnode_modules/\n__pycache__/\ndraft.local\n*.pyc\n' > "$repo/.gitignore"
printf '## Worktree\n\nCarry: None.\nDisposable: node_modules/, __pycache__/, gen/\n' > "$repo/docs/agents/ship.md"
g add .gitignore docs; g commit -qm disposable; g update-ref refs/remotes/origin/main HEAD
cache() { mkdir -p "$wt/node_modules/lodash" "$wt/src/pkg/__pycache__"; : > "$wt/node_modules/lodash/index.js"; : > "$wt/src/pkg/__pycache__/m.pyc"; }
mk 130; cache
out=$(cd "$repo" && bash "$c" 130 2>"$tmp/err"); rc=$?
check_rc "ignored output matching Disposable is removed" 0 "$rc"
check "disposable-only worktree, branch and record are gone" no "$([ -e "$wt" ] || [ -e "$rec/ship-130" ] || g show-ref --verify --quiet refs/heads/fix/task-130 && echo yes || echo no)"
mk 131; cache; : > "$wt/draft.local"; kept 131 ignored-outside-patterns draft.local
mk 132; mkdir "$wt/gen"; printf "n\n" > "$wt/gen/out.txt"; kept 132 unignored-in-pattern-dir gen/out.txt
mk 133; printf 'x\n' > "$wt/tracked"; mkdir "$wt/__pycache__"; : > "$wt/__pycache__/a.pyc"; kept 133 modified-beside-cache tracked
printf '## Worktree\n\nCarry: None.\nDisposable: !node_modules/\n' > "$repo/docs/agents/ship.md"
g add docs; g commit -qm badpat; g update-ref refs/remotes/origin/main HEAD
mk 134
out=$(cd "$repo" && bash "$c" 134 2>"$tmp/err"); rc=$?
check_rc "an unparseable Disposable pattern keeps the worktree" 1 "$rc"
check "an unparseable pattern says probe_failed" probe_failed "$(jq -r .kept <<<"$out")"
for bad in 'node_modules/,,gen/' 'a/*.log' '/gen/'; do
  printf '## Worktree\n\nCarry: None.\nDisposable: %s\n' "$bad" > "$repo/docs/agents/ship.md"
  g add docs; g commit -qm badpat2; g update-ref refs/remotes/origin/main HEAD
  mk 140; out=$(cd "$repo" && bash "$c" 140 2>"$tmp/err"); rc=$?
  check_rc "Disposable '$bad' is unparseable and keeps the worktree" 1 "$rc"
  check "Disposable '$bad' says probe_failed" probe_failed "$(jq -r .kept <<<"$out")"
  git -C "$repo" worktree remove --force "$wt"; g branch -qD fix/task-140; rm -rf "$rec/ship-140" "$rec/scratch-140"
done
printf '## Worktree\n\nCarry: None.\nDisposable: !node_modules/\n' > "$repo/docs/agents/ship.md"
g add docs; g commit -qm badpat3; g update-ref refs/remotes/origin/main HEAD
mk 141; cache; out=$(cd "$repo" && bash "$c" 141 2>"$tmp/err"); rc=$?
check_rc "a bad pattern beside unsaved paths keeps the worktree" 1 "$rc"
check "a bad pattern beside unsaved paths says probe_failed" probe_failed "$(jq -r .kept <<<"$out")"
printf '## Worktree\n\nCarry: None.\nDisposable: n*/\n' > "$repo/docs/agents/ship.md"
g add docs; g commit -qm globdir; g update-ref refs/remotes/origin/main HEAD
mk 142; cache; kept 142 name-slash-is-literal node_modules/lodash/index.js
printf '## Worktree\n\nCarry: None.\n' > "$repo/docs/agents/ship.md"
g add docs; g commit -qm nodisp; g update-ref refs/remotes/origin/main HEAD
mk 135; cache; kept 135 no-disposable-line node_modules/lodash/index.js
printf '## Worktree\n\nCarry: None.\nDisposable: None.\n' > "$repo/docs/agents/ship.md"
g add docs; g commit -qm none; g update-ref refs/remotes/origin/main HEAD
mk 136; cache; kept 136 disposable-none node_modules/lodash/index.js
printf '## Worktree\n\nCarry: None.\nDisposable: *.pyc\n' > "$repo/docs/agents/ship.md"
g add docs; g commit -qm glob; g update-ref refs/remotes/origin/main HEAD
mk 137; mkdir "$wt/pkg"; : > "$wt/pkg/m.pyc"
out=$(cd "$repo" && bash "$c" 137 2>"$tmp/err"); rc=$?
check_rc "an ignored file matching a basename glob is removed" 0 "$rc"
mk 138; mkdir "$wt/pkg"; : > "$wt/pkg/m.pyc"; : > "$wt/draft.local"; kept 138 ignored-outside-glob draft.local
# A nested `dir/sub/` pattern matches only that directory, counted from the
# worktree root (#1624).
printf '.temp/\n.temporary/\n' >> "$repo/.gitignore"
printf '## Worktree\n\nCarry: None.\nDisposable: supabase/.temp/\n' > "$repo/docs/agents/ship.md"
g add .gitignore docs; g commit -qm nested; g update-ref refs/remotes/origin/main HEAD
nested() { mkdir -p "$wt/supabase/.temp"; : > "$wt/supabase/.temp/x"; }
mk 143; nested
out=$(cd "$repo" && bash "$c" 143 2>"$tmp/err"); rc=$?
check_rc "ignored output under a nested Disposable directory is removed" 0 "$rc"
check "the nested-disposable worktree is gone" no "$([ -e "$wt" ] && echo yes || echo no)"
mk 144; nested; mkdir -p "$wt/other/supabase/.temp"; : > "$wt/other/supabase/.temp/x"
kept 144 nested-pattern-elsewhere other/supabase/.temp/x
mk 145; nested; mkdir -p "$wt/supabase/.temporary"; : > "$wt/supabase/.temporary/x"
kept 145 nested-pattern-sibling-prefix supabase/.temporary/x
finish
