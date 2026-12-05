#!/usr/bin/env bash
# setup-skills' codex-config mechanic (#1553): it writes the Codex config entry
# that makes ship's record root writable under the workspace-write sandbox into a
# consumer checkout, merging into a config the owner already has, creates the
# root folder, and a rerun changes nothing.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

cfg=skills/setup-skills/scripts/codex-config.sh
template=skills/setup-skills/codex-config.toml
work=$(mktemp -d); trap 'chmod -R u+w "$work"; rm -rf "$work"' EXIT
export HOME=$work/home
mkdir -p "$HOME"

# This repo's own Codex config is the template, so the entry has one source.
check "this repo's .codex/config.toml is the template" same "$(cmp -s .codex/config.toml "$template" && echo same)"

# A checkout with no config gets the template, and the root folder exists after.
mkdir -p "$work/a"
check "an absent file is created" created "$(bash "$cfg" "$work/a" | jq -r .action)"
check "it is the template, byte for byte" same "$(cmp -s "$work/a/.codex/config.toml" "$template" && echo same)"
check "the record root's folder is created" yes "$(test -d "$HOME/.local/state/ship" && echo yes)"
check "a rerun writes nothing" unchanged "$(bash "$cfg" "$work/a" | jq -r .action)"

# A config holding the owner's own keys keeps them, and gains the entry once.
mkdir -p "$work/b/.codex"
printf 'model = "x"\n\n[features]\nhooks = true\n' > "$work/b/.codex/config.toml"
f=$work/b/.codex/config.toml
check "an existing file is merged" merged "$(bash "$cfg" "$work/b" | jq -r .action)"
check "the owner's keys survive and the table is appended" \
  "$(printf 'model = "x"\n\n[features]\nhooks = true\n\n'; cat "$template")" "$(cat "$f")"
cp "$f" "$work/b.first"
check "a rerun of the merge writes nothing" unchanged "$(bash "$cfg" "$work/b" | jq -r .action)"
check "and leaves the file byte-identical" same "$(cmp -s "$f" "$work/b.first" && echo same)"

# An existing [sandbox_workspace_write] table gains the key under its header.
printf '[sandbox_workspace_write]\nnetwork_access = true\n\n[tui]\nx = 1\n' > "$f"
chmod 640 "$f"
check "a table without the key is merged" merged "$(bash "$cfg" "$work/b" | jq -r .action)"
check "the key lands in that table, its other keys kept" \
  "$(printf '[sandbox_workspace_write]\n'; sed -n 2p "$template"; printf 'network_access = true\n\n[tui]\nx = 1\n')" "$(cat "$f")"
check "the merge leaves no temporary file" '' "$(find "$work/b/.codex" -name 'config.toml.*')"
check "and keeps the file's mode" 640 "$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")"

# The root named anywhere but the table's own key is no entry: a comment, another
# table's key, an indented header and a trailing comment are each read as TOML.
# <config text> <expected action> <expected file>: one case on a fresh checkout.
merge_case() {
  rm -rf "$work/e"; mkdir -p "$work/e/.codex"; printf '%s\n' "$1" > "$work/e/.codex/config.toml"
  check "$4: $2" "$2" "$(bash "$cfg" "$work/e" | jq -r .action)"
  check "$4: the file" "$3" "$(cat "$work/e/.codex/config.toml")"
}
root='"~/.local/state/ship"'
merge_case "# writable_roots = [$root]
model = \"x\"" merged "# writable_roots = [$root]
model = \"x\"

$(cat "$template")" "a commented-out entry"
merge_case "[profiles.p.sandbox_workspace_write]
writable_roots = [$root]" merged "[profiles.p.sandbox_workspace_write]
writable_roots = [$root]

$(cat "$template")" "another table's entry"
merge_case "  [ sandbox_workspace_write ]  # mine
network_access = true" merged "  [ sandbox_workspace_write ]  # mine
writable_roots = [$root]
network_access = true" "an indented, spaced, commented header"
merge_case "[sandbox_workspace_write]
writable_roots = [\"/opt/x\"]  # a [note]" merged "[sandbox_workspace_write]
writable_roots = [\"/opt/x\", $root]  # a [note]" "a one-line writable_roots is extended"
merge_case "[sandbox_workspace_write]
writable_roots = [ ]" merged "[sandbox_workspace_write]
writable_roots = [$root]" "an empty writable_roots is filled"
merge_case "[sandbox_workspace_write]
  writable_roots = [\"/opt/x\", $root]" unchanged "[sandbox_workspace_write]
  writable_roots = [\"/opt/x\", $root]" "an indented entry already naming the root"

# A writable_roots the merge cannot edit as one line is refused, untouched.
# <config text> <label>
refuse_case() {
  rm -rf "$work/c"; mkdir -p "$work/c/.codex"; printf '%s\n' "$1" > "$work/c/.codex/config.toml"
  out=$(bash "$cfg" "$work/c" 2>/dev/null); rc=$?
  check_rc "$2 exits 1" 1 "$rc"
  check "$2: its error names the entry to add" yes \
    "$(grep -qF "$root" <<<"$(jq -r .error <<<"$out")" && echo yes || echo no)"
  check "$2: the file is left as it was" "$1" "$(cat "$work/c/.codex/config.toml")"
}
refuse_case "[sandbox_workspace_write]
writable_roots = [
  \"/opt/x\",
]" "a multi-line writable_roots"
merge_case "[\"sandbox_workspace_write\"]
network_access = true" merged "[\"sandbox_workspace_write\"]
writable_roots = [$root]
network_access = true" "a quoted header"
merge_case "[sandbox_workspace_write]
writable_roots = ['~/.local/state/ship']" unchanged "[sandbox_workspace_write]
writable_roots = ['~/.local/state/ship']" "a single-quoted root"
merge_case "[sandbox_workspace_write]
writable_roots = [\"~/.local/state/ship-old\"]" merged "[sandbox_workspace_write]
writable_roots = [\"~/.local/state/ship-old\", $root]" "a near-miss root"
merge_case "[sandbox_workspace_write]
writable_roots = [\"/opt/x\",]" merged "[sandbox_workspace_write]
writable_roots = [\"/opt/x\", $root]" "a trailing comma in writable_roots"
refuse_case "note = \"\"\"
[sandbox_workspace_write]
writable_roots = [$root]
\"\"\"" "a multi-line string that names the root"
merge_case "x = 1 # see \"\"\"" merged "x = 1 # see \"\"\"

$(cat "$template")" "triple quotes in a comment"
refuse_case "$(printf '[sandbox_workspace_write]\r\nnetwork_access = true\r')" "CRLF line endings"
refuse_case 'note = """
[sandbox_workspace_write]
"""' "a multi-line string"
refuse_case "sandbox_workspace_write.writable_roots = [\"/opt/x\"]" "a dotted top-level key"
refuse_case "sandbox_workspace_write = { writable_roots = [\"/opt/x\"] }" "an inline table"

# A root folder that cannot be created writes nothing, so a rerun can finish.
rm -rf "$HOME/.local"; mkdir -p "$HOME/.local"; chmod a-w "$HOME/.local"
mkdir -p "$work/d"
if [ "$(id -u)" -ne 0 ]; then
  out=$(bash "$cfg" "$work/d" 2>/dev/null); rc=$?
  check_rc "an uncreatable root folder exits 1" 1 "$rc"
  check "its error names the folder" yes "$(grep -qF "$HOME/.local/state/ship" <<<"$(jq -r .error <<<"$out")" && echo yes || echo no)"
  check "and no config is written" no "$(test -e "$work/d/.codex/config.toml" && echo yes || echo no)"
else
  skipped "uncreatable root folder: root writes through a-w"
fi
chmod u+w "$HOME/.local"

if [ "$(id -u)" -ne 0 ]; then
  rm -rf "$work/f"; mkdir -p "$work/f/.codex"; printf 'x = 1\n' > "$work/f/.codex/config.toml"
  chmod a-r "$work/f/.codex/config.toml"
  check_rc "an unreadable file exits 1" 1 "$(bash "$cfg" "$work/f" >/dev/null 2>&1; echo $?)"
  chmod u+r "$work/f/.codex/config.toml"
else
  skipped "unreadable file: root reads through a-r"
fi

check_rc "a bare call exits 2" 2 "$(bash "$cfg" >/dev/null 2>&1; echo $?)"

finish
