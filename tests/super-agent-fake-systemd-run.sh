#!/usr/bin/env bash
# The fake `systemd-run`, which `sa_fake_install` (tests/super-agent-fake.sh) copies onto
# the test's PATH. It records its call in `$SA_FAKE/calls` and starts the command with
# setsid (so sa_stop_watcher's session kill reaches it), its output appended where the
# `-p StandardOutput=append:<file>` and `-p StandardError=append:<file>` properties say.
# Like a real user unit it sees none of the caller's environment but what `-E <name>`
# forwards, plus HOME (the manager's) and SA_FAKE (the fakes' own state).
set -uo pipefail
printf 'systemd-run %s\n' "$*" >> "$SA_FAKE/calls"
out=/dev/null err=/dev/null envs=("HOME=$HOME" "SA_FAKE=$SA_FAKE")
while [ $# -gt 0 ]; do
  case $1 in
    -p) case $2 in StandardOutput=append:*) out=${2#*append:} ;; StandardError=append:*) err=${2#*append:} ;; esac; shift 2 ;;
    -E) envs+=("$2=${!2:-}"); shift 2 ;;
    -*) shift ;;
    *) break ;;
  esac
done
setsid env -i "${envs[@]}" "$@" </dev/null >>"$out" 2>>"$err" &
