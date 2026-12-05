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
    "$(jq --arg p "sandbox mode: cannot write $repo/.git;" 'any(.reasons[]; startswith($p))' <<<"$out")"
  check_rc "and the run is not actionable" 1 "$rc"
  check "on Claude Code the same git directory is not probed" 0 "$(pf "$repo" CLAUDECODE=1 | mode_reasons)"
  chmod u+w "$repo/.git"
  wtgit=$(git -C "$work/wt" rev-parse --absolute-git-dir)
  chmod a-w "$wtgit"
  check "on Codex, a linked worktree's read-only git directory is caught too" 1 \
    "$(pf "$work/wt" CODEX_THREAD_ID=t | mode_reasons)"
  chmod u+w "$wtgit"

  # The record root read-only, as Codex leaves ~/.local/state without the
  # writable-roots setting (#1553): the run stops here, not at run-file init.
  state=$work/state; mkdir -p "$state"; chmod a-w "$state"
  root_reason() { jq -r '[.reasons[] | select(startswith("record root not writable: "))] | length'; }
  out=$(pf "$repo" CODEX_THREAD_ID=t XDG_STATE_HOME="$state")
  check "on Codex, an unwritable record root stops the run" 1 "$(root_reason <<<"$out")"
  check "and the reason names the root, the writable-roots fix and project trust" true \
    "$(jq --arg r "$state/ship/" --arg f "add \"$state/ship\" to sandbox_workspace_write.writable_roots in .codex/config.toml" \
      --arg t "trust the project" \
      'any(.reasons[]; startswith("record root not writable: " + $r) and contains($f) and contains($t))' <<<"$out")"
  check "on Claude Code the record root is not probed" "$(pf "$repo" CLAUDECODE=1)" \
    "$(pf "$repo" CLAUDECODE=1 XDG_STATE_HOME="$state")"
  chmod u+w "$state"
  check "on Codex, a missing record root folder is created and passes" "0 true" \
    "$(pf "$repo" CODEX_THREAD_ID=t XDG_STATE_HOME="$work/state2" | root_reason) $(test -d "$work/state2/ship" && echo true)"
else
  skipped "read-only git directories and record root: root writes through a-w"
fi

# The host call failing, as `gh` with no network does.
rm -rf "$SHIP_FAKE"; mkdir -p "$SHIP_FAKE"; : > "$SHIP_FAKE/host_identity.1.fail"
out=$(pf "$repo" CODEX_CI=1); rc=$?
check_rc "on Codex, a failed host call is host-unreachable" 2 "$rc"
check "and names auto-review mode" true \
  "$(jq '.reasons[0] | startswith("host-unreachable: cannot read the signed-in identity; run Codex in auto-review mode")' <<<"$out")"
check "on Claude Code the same failure names no mode" 0 "$(pf "$repo" CLAUDECODE=1 | mode_reasons)"

finish
