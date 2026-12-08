#!/usr/bin/env bash
# The fake `systemd-run`, which `sa_fake_install` (tests/super-agent-fake.sh) copies onto
# the test's PATH. It records its call in `$SA_FAKE/calls` and starts the command with
# setsid (so sa_stop_watcher's session kill reaches it), its output appended where the
# `-p StandardOutput=append:<file>` and `-p StandardError=append:<file>` properties say.
printf 'systemd-run %s\n' "$*" >> "$SA_FAKE/calls"
out=/dev/null err=/dev/null
while [ $# -gt 0 ]; do
  case $1 in
    -p) case $2 in StandardOutput=append:*) out=${2#*append:} ;; StandardError=append:*) err=${2#*append:} ;; esac; shift 2 ;;
    -E) shift 2 ;;
    -*) shift ;;
    *) break ;;
  esac
done
setsid "$@" </dev/null >>"$out" 2>>"$err" &
