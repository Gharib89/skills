#!/usr/bin/env bash
# Every mechanic answers `--help` with its usage line on stdout, then its own
# header's `stdout:` block (up to, not including, its `exit:` line), exit 0 and
# nothing on stderr, so a run looks a mechanic's flags and answer fields up by
# asking the script.
# The usage strings are written out here rather than read from the scripts: a
# case that lifted the string from the file it checks would pass whatever the
# file said. The other half of the contract, that the answer comes before the
# adapter loads, is not testable from here: loading an adapter makes no host
# call, so `tests/run.sh`'s host stub stays empty either way.
# `scripts/contract-check.sh`'s check 5 proves that half, by running each
# mechanic from a directory where no origin remote resolves.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

dir=skills/ship-run/scripts
errfile=$(mktemp); trap 'rm -f "$errfile"' EXIT
covered=""

help_case() { # <mechanic> <usage>
  local m=$1 usage=$2 out rc
  covered="$covered$m
"
  out=$(bash "$dir/$m.sh" --help 2>"$errfile"); rc=$?
  check "$m --help opens with its usage" "$usage" "$(sed -n 1p <<<"$out")"
  check "$m --help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
  check "$m --help stops before the exit line" 0 "$(grep -c '^exit:' <<<"$out")"
  check_rc "$m --help exits 0" 0 "$rc"
  check "$m --help writes nothing on stderr" "" "$(cat "$errfile")"
}

help_case audit-ledger  'usage: audit-ledger before|after|recipe|list|teardown <verification>|keep <entry>|lock <resource> [--wait <seconds>]|unlock <resource>|clean [--closes <issue>] --issue <slug> [--scratchpad <dir>]'
help_case base-fresh     'usage: base-fresh [--base <ref>]'
help_case carry-check   'usage: carry-check [<file>...]'
help_case ci-wait        'usage: ci-wait <pr> [--sha <sha>, the head to wait for, default the local HEAD when on the PR head branch, else none; a window closing first is timeout] [--timeout <s>, at least the no-checks grace (120s, 0 where the profile has Legs: None. and No-checks legal: yes)] [--interval <s>] [--rerun-failed, wait out the pending leg checks, then re-run each failing one once] [--cursor <c>, the cursor a pending answer carried, to resume that window; not with --timeout] [--save <issue|slug>, write each settled answer as ci-wait.json beside the Run file of that issue or slug] [--scratchpad <dir>, the record root run-file init took, with --save]'
help_case cleanup        'usage: cleanup <issue> | cleanup none <branch>'
help_case comment-issue  'usage: comment-issue <issue> --body-file <path>'
help_case comment-pr     'usage: comment-pr <pr> --body-file <path>'
help_case dropped-lines  'usage: dropped-lines [--base <ref>]'
help_case file-issue     'usage: file-issue [--repo <owner>/<repo>] --title "<title>" --body-file <path> --label <marker> [--distinct-from <n>[,<n>]] [--outside-scope "<reason>"]'
help_case isolate        'usage: isolate <issue|none> <type> <slug> [--carry <file>...] [--in-place] (from a host-launched worktree on a <type>/<slug>-<issue> branch: adopts it, reused true) | isolate <issue> <type> <slug> --rework [--carry <file>...] | isolate --audit <pr> <branch> [--report-only] [--carry <file>...]'
help_case list-prs       'usage: list-prs --open'
help_case manage-issue   'usage: manage-issue <issue> take [--fresh]|release|handback "<reason>"|close'
help_case merge          'usage: merge <pr> <issue|none> <head> [--worktree <path>, the feature checkout to run the main-checkout lookup and the base freshness check from, and whose claim nonce a release removes, default the current directory; teardown is cleanup, run after this] [--run <issue|slug>, the run whose Run file holds the admission record, default the issue, required for none] [--closes <sub-issue>, the issue the PR of a split run closes, <issue> staying open]'
help_case open-pr        'usage: open-pr <issue|none> --title "<subject>" --body-file <path> [--closes <sub-issue>, the one issue a split run closes, <issue> staying open] | open-pr <issue|none> --verify [--closes <sub-issue>] | open-pr <issue|none> --rework'
help_case poll-pr        'usage: poll-pr <pr> [--reviewer <name> [--since <iso>, default the latest request of that reviewer on the host], whose workflow run or native status, under a comment transport, holds the window open past --timeout, to 1800s after that request, or after the window start without one] [--ci-pending-ok, with --reviewer: a landed round ends the poll while checks are pending] [--brief, or --brief --full <id>[,<id>]|open to read those rounds or threads whole] [--sha <sha>, the head to wait for, default the local HEAD when on the PR head branch, else none; a window closing first is done: false] [--timeout <s>] [--interval <s>] [--cursor <c>, the cursor a status: pending answer carried, to resume its window; no --since or --timeout; a call holds the tool at most 540s]'
help_case preflight      'usage: preflight <issue|none> [--unattended] | preflight <issue> --rework [--feedback] | preflight <issue> --resume | preflight --audit <pr> | preflight canary'
help_case prepare        'usage: prepare [--unattended]'
help_case read-issue     'usage: read-issue <issue>'
help_case read-pr        'usage: read-pr <pr>'
help_case protections    'usage: protections <pr>'
help_case reflect        'usage: reflect <issue> <pr|url>'
help_case revert-red     'usage: revert-red <test> <path>... [--fix <commit> | --mutant <patch>] [--cwd <dir>] [-- <command>...]'
help_case post-thread    'usage: post-thread <pr> <path> <line> --body-file <path>'
help_case reply-thread   'usage: reply-thread <pr> <thread-id> --body-file <path>'
help_case request-review 'usage: request-review <pr> --reviewer <name>'
help_case resolve-thread 'usage: resolve-thread <pr> <thread-id>'
help_case run-file      'usage: run-file init <issue|slug> [--scratchpad <dir>] [--rebuild] [--state <n>=<spec>] [--tripwires <t>] [--verifications <v>] [--reviewers <r>] [--legs <l>] [--from-profile [<path>]] [--criteria <file|->] | open <n> | next <n> | close <n> [--result <name>=<word>[: <note>]] [--head <sha>] | skip <n> <reason> | grade <patch|minor|breaking> | gate record <file|-> [--head <sha>] | gate read --head <sha> | gate clean <ci-file|-> --head <sha> | gate summary <pr> | gate admit <clean <ci-file|->|human|waiver> [--ruling <text>] --head <sha> | timing | ran <name>... <where> | prove <test> <path>... [--fix <commit> | --mutant <patch>] [--cwd <dir>] <where> [-- <command>...] | probe <ref> <where> -- <command>... | suite <name> <where> -- <command>... | call <why> <where> -- <command>... | retract criterion <n> <reason> | retract ran <name> <reason> | tasks | summary | note <section> <line> [<section> <line>]..., each taking <where>: --file <path> or --issue <n|slug> [--scratchpad <dir>, default ${XDG_STATE_HOME:-~/.local/state}/ship/<repo key>] resolving <root>/ship-<issue>/run.md'
help_case screenshots    'usage: screenshots <pr> push <dir> --head <sha> --lead <text> [--baselines <globs>] | screenshots <pr> prune'
help_case select         'usage: select'
help_case tooling        'usage: tooling [--install]'
help_case update-issue-body 'usage: update-issue-body <issue> [--repo <owner>/<repo>] --section <name> --body-file <path>'
help_case update-pr-body 'usage: update-pr-body <pr> (--section <name> [--drop-records] | --preamble) --body-file <path> [--section <name> [--drop-records] --body-file <path>]...'
help_case update-pr-title 'usage: update-pr-title <pr> --title "<subject>"'

# The block is the script's own header, comment marker stripped and indentation
# kept, so a field a header names is a field --help names.
check "read-issue --help carries its header's field list" 1 \
  "$(bash "$dir/read-issue.sh" --help | grep -c '^stdout: {')"
check "select --help, whose header has no exit line, stops at the header's end" 0 \
  "$(bash "$dir/select.sh" --help | grep -c 'set -uo')"

# A mechanic added without a case above would leave the contract untested for
# the one mechanic nobody thought about.
present=""
for path in "$dir"/*.sh; do
  m=${path##*/}; m=${m%.sh}
  [ "$m" = _lib ] || present="$present$m
"
done
check "every mechanic has a case" "$(printf '%s' "$present" | sort)" "$(printf '%s' "$covered" | sort)"

finish
