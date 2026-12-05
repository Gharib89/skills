#!/usr/bin/env bash
# Writes the Codex config entry that makes ship's record root writable under
# Codex's workspace-write sandbox into a checkout, from the template beside this
# skill (codex-config.toml, which this source repo's own .codex/config.toml
# equals), and creates that root folder.
#
#   codex-config <checkout>
#
# Codex drops XDG_STATE_HOME from its shell commands and leaves ~/.local/state
# read-only, so run-file init cannot write ${XDG_STATE_HOME:-~/.local/state}/ship
# there (#1553). Measured on Codex 0.174.0: a trusted project's
# .codex/config.toml honors sandbox_workspace_write.writable_roots, expands `~`
# in it, and leaves a listed root that does not exist yet read-only; hence the
# folder is created here, before anything is written, so a failure leaves the
# checkout untouched and a rerun can finish.
#
# An absent <checkout>/.codex/config.toml becomes the template. A file already
# naming the root is left untouched, so a rerun changes no byte. Otherwise the
# template's writable_roots line goes under an existing [sandbox_workspace_write]
# header, or the template's table is appended. A file setting writable_roots or
# sandbox_workspace_write any other way is refused, since editing its TOML by
# hand could drop the owner's roots: the error names the entry to add.
#
# stdout: {"file": "<path>", "action": "created"|"merged"|"unchanged"}
# exit: 0 · 1 a file the merge cannot edit, an uncreatable root folder, or a
#   failed write · 2 usage
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../ship-run/scripts/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }

usage='usage: codex-config <checkout>'
ship_help "$usage" "$@"
[ $# -eq 1 ] && [ -d "$1" ] || ship_tooling "$usage"
template=$(dirname "${BASH_SOURCE[0]}")/../codex-config.toml
file=$1/.codex/config.toml
entry=$(grep '^writable_roots' "$template")
answer() { jq -cn --arg f "$file" --arg a "$1" '{file: $f, action: $a}'; }

mkdir -p "$HOME/.local/state/ship" 2>/dev/null ||
  ship_fail "cannot create $HOME/.local/state/ship, the root the Codex entry names: create it outside any sandbox and rerun"

if [ ! -e "$file" ]; then
  mkdir -p "$1/.codex" && cp "$template" "$file" || ship_fail "cannot write $file"
  answer created; exit 0
fi
grep -qF '"~/.local/state/ship"' "$file" && { answer unchanged; exit 0; }
if grep -v '^\[sandbox_workspace_write\][[:space:]]*$' "$file" | grep -qE 'writable_roots|sandbox_workspace_write'; then
  ship_fail "$file sets sandbox_workspace_write.writable_roots already: add \"~/.local/state/ship\" to it by hand"
fi

# Written beside the file and renamed over it, so an interrupted run leaves the
# old file whole; cp -p first gives the copy the file's mode.
tmp=$(mktemp "$file.XXXXXX") && trap 'rm -f "$tmp"' EXIT && cp -p "$file" "$tmp" || ship_fail "cannot write $file"
if grep -q '^\[sandbox_workspace_write\]' "$file"; then
  SHIP_ENTRY=$entry awk '{ print } /^\[sandbox_workspace_write\]/ { print ENVIRON["SHIP_ENTRY"] }' "$file" > "$tmp"
else
  { cat "$file"; printf '\n'; cat "$template"; } > "$tmp"
fi && mv "$tmp" "$file" || ship_fail "cannot write $file"
answer merged
