#!/usr/bin/env bash
# Shared by the open-pr tests that name a `branch` first: a throwaway repo on
# that branch whose origin names a host and whose pushes land in a local bare
# repo, over the Host fake. Sourced from the repo root after tests/lib.sh, never run.
# shellcheck disable=SC2034,SC2154 # the sourcing test sets and reads these
open=$PWD/skills/ship-run/scripts/open-pr.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo; bare=$work/origin.git; export SHIP_FAKE=$work/fake
g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }
{
  g init -q --bare "$bare"
  g init -q "$repo"
  git -C "$repo" remote add origin https://github.com/owner/repo.git
  git -C "$repo" config "url.$bare.pushInsteadOf" https://github.com/owner/repo.git
  git -C "$repo" config --add "url.$bare.pushInsteadOf" https://dev.azure.com/org/proj/_git/repo
  g -C "$repo" commit -q --allow-empty -m init
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  g -C "$repo" checkout -q -b "$branch"
  g -C "$repo" commit -q --allow-empty -m work
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }
export SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh XDG_STATE_HOME=$work/state
reset()  { rm -rf "$SHIP_FAKE"; mkdir -p "$SHIP_FAKE"; git -C "$bare" update-ref -d "refs/heads/$branch" 2>/dev/null; }
pushed() { git -C "$bare" rev-parse -q --verify "refs/heads/$branch" >/dev/null && echo pushed || echo none; }
fx()     { printf '%s\n' "$2" > "$SHIP_FAKE/$1.1.json"; }
