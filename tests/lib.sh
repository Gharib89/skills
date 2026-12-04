#!/usr/bin/env bash
# Assertions for the repo's unit tests. Sourced by every tests/*.test.sh.
#
#   source tests/lib.sh
#   check     "<case>" "<expected>" "<actual>"
#   check_rc  "<case>" <expected-rc> <actual-rc>
#   skipped   "<case>"           # a case this runner cannot prove, named on stdout
#   finish                      # exits 0 all cases passed, 1 otherwise
#   ceiling_copy <dir> <since> <s>  # a copy of ship's scripts whose poll-pr
#                                   # ceiling ends <s> seconds after the call
#   git_shim <file> <real git> <url> [<line>]  # a preflight fixture's git,
#                                   # answering origin's URL as <url>
#
# A failing case prints its name and a diff on stderr, so `tests/run.sh` and
# the local gate report which assertion broke rather than that something did.
# Nothing is printed for a passing case: the gate's log is evidence, not noise.
TEST_NAME=$(basename "${BASH_SOURCE[1]:-$0}" .test.sh)
# The stop hook runs the turn rung under a CHECK_DEADLINE that a test inherits,
# and a nested `scripts/check.sh` would answer over-budget once it passes. A
# case that wants a deadline sets its own, inline.
unset CHECK_DEADLINE
# Ship's mechanics refuse a run whose agent runtime they cannot tell
# (skills/ship-run/scripts/lib/runtime.sh), and CI sets no runtime's markers, so
# every test runs as Claude Code unless a case sets its own markers.
export CLAUDECODE=1
unset CODEX_THREAD_ID CODEX_CI
_failed=0

check() { # <case> <expected> <actual>
  [ "$2" = "$3" ] && return 0
  _failed=1
  { printf 'FAIL %s: %s\n' "$TEST_NAME" "$1"
    diff <(printf '%s\n' "$2") <(printf '%s\n' "$3") | sed 's/^/    /'
  } >&2
}

check_rc() { # <case> <expected-rc> <actual-rc>
  [ "$2" = "$3" ] && return 0
  _failed=1
  printf 'FAIL %s: %s (expected exit %s, got %s)\n' "$TEST_NAME" "$1" "$2" "$3" >&2
}

skipped() { printf 'skipped %s: %s\n' "$TEST_NAME" "$1"; }

finish() { exit "$_failed"; }

# A preflight fixture's origin is a bare path, so a `git` at <file> answers
# `remote get-url origin` with the <url> host detection needs, runs <line> (a
# shell line over "$@") when given, and hands every other call to <real git>.
git_shim() { # <file> <real git> <url> [<line>]
  printf '#!/usr/bin/env bash\n[ "$*" = "remote get-url origin" ] && { echo %q; exit 0; }\n%s\nexec %q "$@"\n' \
    "$3" "${4:-}" "$2" > "$1"
  chmod +x "$1"
}

# poll-pr's ceiling counts from the request (#952), and a fixture dates its
# request in the past, so a case that holds a window runs a copy of ship's
# scripts whose ceiling is the request's age plus the seconds it allows.
ceiling_copy() { # <dir> <since> <seconds past the call>
  cp -R skills/ship-run/scripts "$1"
  sed -i.bak "s/^ceiling=1800\$/ceiling=\$((\$(date +%s) - $(jq -rn --arg s "$2" '$s | fromdateiso8601') + $3))/" \
    "$1/poll-pr.sh"
}
