#!/usr/bin/env bash
# No shipped script writes `$name` straight before a non-ASCII character (#1582).
# macOS's system Bash 3.2 reads those bytes as part of the variable name, so
# "$start→$end" expands `$start→` to nothing there and the Run file's closed
# phase row loses its start time. Braces end the name on every Bash.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

hits=$(grep -rnP '\$[A-Za-z_][A-Za-z_0-9]*[^\x00-\x7F]' skills scripts --include='*.sh' || true)
check 'no $name runs into a non-ASCII character' "" "$hits"
finish
