#!/usr/bin/env bash
# preflight checks a Codex run's sandbox before any work (#1510): Codex's
# default sandbox leaves the git folder read-only and `gh` with no network, so
# on Codex a failed write into the git directory, or a failed host call, stops
# the run naming auto-review mode. Claude Code runs are not probed.
#
# Driven over the Host fake inside a throwaway GitHub-origin checkout.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT
repo=$work/repo
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh HOME=$work/home
mkdir -p "$repo/docs/agents" "$SHIP_FAKE" "$HOME"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
printf '## Coding standards\n\ndocs/x.md\n' > "$repo/docs/agents/ship.md"
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit -qm seed
git -C "$repo" worktree add -q "$work/wt" -b wt
unset CLAUDECODE CLAUDE_CODE_REMOTE CODEX_THREAD_ID CODEX_CI
host_ok() { rm -rf "$SHIP_FAKE"; mkdir -p "$SHIP_FAKE"; printf 'me\n' > "$SHIP_FAKE/host_identity.1.json"; printf 'true\n' > "$SHIP_FAKE/host_can_push.1.json"; }

# <dir> [<VAR=value>...]: preflight none's JSON, run from <dir> with the markers.
pf() { local d=$1; shift; ( cd "$d" && env "$@" bash "$scripts/preflight.sh" none 2>/dev/null ); }
mode_reasons() { jq -r '[.reasons[] | select(test("auto-review mode"))] | length'; }

host_ok
check "on Codex, a writable git directory and a working host call raise no sandbox reason" 0 \
  "$(pf "$repo" CODEX_THREAD_ID=t | mode_reasons)"

# The git directory read-only, as Codex's workspace-write sandbox leaves it: the
# main checkout's, then a linked worktree's own. Root writes through a-w, so the
# cases skip there.
if [ "$(id -u)" -ne 0 ]; then
  chmod a-w "$repo/.git"
  out=$(pf "$repo" CODEX_THREAD_ID=t); rc=$?
  check "on Codex, a read-only git directory stops the run naming auto-review mode" 1 "$(mode_reasons <<<"$out")"
  check "and the reason names the git directory" true \
    "$(jq -r '.reasons[]' <<<"$out" | grep -q "^sandbox mode: cannot write $repo/.git;" && echo true)"
  check_rc "and the run is not actionable" 1 "$rc"
  check "on Claude Code the same git directory is not probed" 0 "$(pf "$repo" CLAUDECODE=1 | mode_reasons)"
  chmod u+w "$repo/.git"
  wtgit=$(git -C "$work/wt" rev-parse --absolute-git-dir)
  chmod a-w "$wtgit"
  check "on Codex, a linked worktree's read-only git directory is caught too" 1 \
    "$(pf "$work/wt" CODEX_THREAD_ID=t | mode_reasons)"
  chmod u+w "$wtgit"
else
  skipped "read-only git directories: root writes through a-w"
fi

# The host call failing, as `gh` with no network does.
rm -rf "$SHIP_FAKE"; mkdir -p "$SHIP_FAKE"; : > "$SHIP_FAKE/host_identity.1.fail"
out=$(pf "$repo" CODEX_CI=1); rc=$?
check_rc "on Codex, a failed host call is host-unreachable" 2 "$rc"
check "and names auto-review mode" true \
  "$(jq -r '.reasons[0]' <<<"$out" | grep -q '^host-unreachable: cannot read the signed-in identity; run Codex in auto-review mode' && echo true)"
check "on Claude Code the same failure names no mode" 0 "$(pf "$repo" CLAUDECODE=1 | mode_reasons)"

finish
