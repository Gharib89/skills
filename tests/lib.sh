#!/usr/bin/env bash
# Assertions for the repo's unit tests. Sourced by every tests/*.test.sh.
#
#   source tests/lib.sh
#   check     "<case>" "<expected>" "<actual>"
#   check_rc  "<case>" <expected-rc> <actual-rc>
#   skipped   "<case>"           # a case this runner cannot prove, named on stdout
#   node_suite "<case>" <test.mjs>...  # `node --test` over the files, as one case
#   step_script <file> <step line>  # a workflow step's `run: |` body
#   finish                      # exits 0 all cases passed, 1 otherwise
#   ceiling_copy <dir> <since> <s>  # a copy of ship's scripts whose poll-pr
#                                   # ceiling ends <s> seconds after the call
#   crlf_jq                     # from here in this subshell, jq writes CRLF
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

# The `run: |` body, dedented, of the first step whose opening line, indent aside,
# is <step line> (`- id: issue`); nothing when there is none. The file is a
# workflow or a Markdown template that carries one.
step_script() { # <file> <step line>
  awk -v step="$2" '
    { line = $0; sub(/^ */, "", line) }
    line == step { s = 1; next }
    s && !r && line == "run: |" { r = 1; next }
    r { if ($0 == "") { print; next }
        match($0, /^ */)
        if (!ind) ind = RLENGTH
        if (RLENGTH < ind) exit
        print substr($0, ind + 1) }' "$1"
}

# On a failure: up to 5 failing tests by name (a failing group counts as one),
# the first one's detail under it, led by the error where its file did not load.
# All of it fits the 20 lines tests/run.sh repeats at the end of its report. TAP
# is asked for by name: Node's default reporter is `spec`, whose text Node says
# not to parse. A test's message sits in a YAML block that only a `...` at the
# block's own indent ends, so TAP quoted inside one is not read as a result. Node
# writes a `#` in a test's name as `\#`, so only a real directive follows a space.
node_suite() { # <case> <test.mjs>...
  local out rc
  out=$(node --test --test-reporter=tap --test-timeout=180000 "${@:2}" 2>&1); rc=$?
  [ "$rc" -eq 0 ] || awk '
    { last = $0 }
    inside && $0 == indent "..." { inside = left = 0; error = ""; next }
    inside && left > 0 && index($0, indent "exitCode: ") == 1 && error != "" { print error; left-- }
    inside { if (left > 0 && !/^ *(duration_ms|type): /) { print; left-- } next }
    /^ *---$/ { inside = 1; indent = substr($0, 1, length($0) - 3); next }
    /^# [A-Za-z]*Error/ { error = $0 }
    /^ *not ok / && !/ # TODO/ { if (++n <= 5) print; if (n == 1) left = 12 }
    END { if (!n) print last }' <<<"$out" >&2
  check_rc "$1" 0 "$rc"
}

skipped() { printf 'skipped %s: %s\n' "$TEST_NAME" "$1"; }

finish() { exit "$_failed"; }

# jq as it runs on Windows, where stdout is in text mode and each line it writes
# ends in CRLF. Call it inside the `$( )` that drives the code under test, so the
# case's own fixtures keep the real jq.
crlf_jq() { jq() { command jq "$@" | sed $'s/$/\r/'; }; }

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
