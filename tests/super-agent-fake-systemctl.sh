#!/usr/bin/env bash
# The fake `systemctl`, which `sa_fake_install` (tests/super-agent-fake.sh) copies onto
# the test's PATH; its answers are described in that file's header.
set -uo pipefail
printf 'systemctl %s\n' "$*" >> "$SA_FAKE/calls"
[ "$*" = "--user is-active super-agent-wake.timer" ] || exit 1
[ ! -f "$SA_FAKE/timer-unreadable" ] || { echo 'Failed to connect to bus' >&2; exit 1; }
[ ! -f "$SA_FAKE/timer-inactive" ] || { echo inactive; exit 3; }
echo active
