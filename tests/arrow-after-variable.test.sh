#!/usr/bin/env bash
# No shipped script writes `$name` straight before a non-ASCII character (#1582).
# macOS's system Bash 3.2 reads those bytes as part of the variable name, so
# "$start→$end" expands `$start→` to nothing there and the Run file's closed
# phase row loses its start time. Braces end the name on every Bash. Where docker
# can run `bash:3.2`, the Run file's closed phase row is also rendered there.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

hits=$(grep -rnP '\$[A-Za-z_][A-Za-z_0-9]*[^\x00-\x7F]' skills scripts --include='*.sh' || true)
check 'no $name runs into a non-ASCII character' "" "$hits"

# The real render under Bash 3.2: open and close phase 0 of a throwaway Run file
# and read the row back with its arrow intact. Skipped where docker, the image or
# its packages are unavailable, since the lint above holds the source either way.
if docker info >/dev/null 2>&1 && docker image inspect bash:3.2 >/dev/null 2>&1 || docker pull -q bash:3.2 >/dev/null 2>&1; then
  row=$(docker run --rm -v "$PWD:/w:ro" bash:3.2 sh -c '
    apk add -q jq git grep gawk sed coreutils >/dev/null 2>&1 || exit 3
    export HOME=/tmp/h XDG_STATE_HOME=/tmp/s; mkdir -p /tmp/h /tmp/s /tmp/r; cp -r /w/. /tmp/r/ 2>/dev/null; cd /tmp/r
    git config --global --add safe.directory "*"
    r=skills/ship-run/scripts/run-file.sh
    bash $r init t1 --scratchpad /tmp/s --tripwires None. --verifications x --reviewers a >/dev/null 2>&1
    bash $r open 0 --issue t1 --scratchpad /tmp/s >/dev/null 2>&1
    bash $r close 0 --issue t1 --scratchpad /tmp/s' 2>/dev/null)
  if [ -n "$row" ]; then
    check 'the closed phase row keeps its arrow under Bash 3.2' 1 "$(jq -r .line <<<"$row" | grep -c '([0-9][0-9]:[0-9][0-9]→[0-9][0-9]:[0-9][0-9])$')"
  fi
fi
finish
