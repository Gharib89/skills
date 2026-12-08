#!/usr/bin/env bash
# skills/setup-harness/templates/install-release.sh: the local fallback for a
# `go install` tool on a host without Go. The subject is its contract: exit 0
# only once the asset's checksum matched and the binary sits in ~/.local/bin;
# a mismatch, an asset missing from the release or its checksums file, an
# unknown tool or a cloud session exits non-zero with nothing installed. Then
# the cloud setup row reference/cloud.md gives such a tool: go when present,
# the helper otherwise, and no download in a cloud session.
# curl and uname are stubs: curl serves the fixture's release directory and
# logs each URL, uname answers the OS and architecture a case sets.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

fixture=$(mktemp -d); trap 'rm -rf "$fixture"' EXIT
template=$PWD/skills/setup-harness/templates/install-release.sh
bash_bin=$(command -v bash)
bin=$fixture/bin rel=$fixture/releases log=$fixture/log
mkdir -p "$bin" "$rel"

cat > "$bin/curl" <<STUB
#!$bash_bin
url=\${*: -1}; echo "\$url" >> "$log"
out=; while [ \$# -gt 0 ]; do [ "\$1" = -o ] && out=\$2; shift; done
f="$rel/\${url#https://github.com/}"
[ -f "\$f" ] || { echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; }
cp "\$f" "\$out"
STUB
cat > "$bin/uname" <<STUB
#!$bash_bin
case "\$1" in -s) echo "\${UNAME_S:-Linux}" ;; -m) echo "\${UNAME_M:-x86_64}" ;; esac
STUB
chmod +x "$bin/curl" "$bin/uname"
sha() { sha256sum "$1" | cut -d' ' -f1; }

# A release of `faketool` v1.2.3 at owner/fake: a linux_amd64 tarball and a
# darwin_arm64 raw binary, both in the checksums file, so a case can corrupt one.
d=$rel/owner/fake/releases/download/v1.2.3; mkdir -p "$d" "$fixture/pkg"
printf '#!/bin/sh\necho 1.2.3\n' > "$fixture/pkg/faketool"; chmod +x "$fixture/pkg/faketool"
tar -czf "$d/faketool_1.2.3_linux_amd64.tar.gz" -C "$fixture/pkg" faketool
cp "$fixture/pkg/faketool" "$d/faketool_v1.2.3_darwin_arm64"
{ echo "$(sha "$d/faketool_1.2.3_linux_amd64.tar.gz")  faketool_1.2.3_linux_amd64.tar.gz"
  echo "$(sha "$d/faketool_v1.2.3_darwin_arm64")  faketool_v1.2.3_darwin_arm64"
} > "$d/sums.txt"

# The template with its configuration block filled the way setup-harness fills
# it: one row per tool whose catalog entry carries `Release:`.
helper=$fixture/repo/.claude/hooks/install-release.sh
mkdir -p "${helper%/*}"
awk -v cfg="RELEASES='faketool|owner/fake|faketool_{version}_{os}_{arch}.{archive}|sums.txt
rawtool|owner/fake|faketool_{tag}_{os}_{arch}|sums.txt'" '
  /^# >>> setup-harness/ { print; print cfg; skip = 1; next }
  /^# <<< setup-harness/ { skip = 0 }
  !skip' "$template" > "$helper"
chmod +x "$helper"

# install [VAR=value...] -- <args>: run the helper with a fresh HOME; sets rc, err.
install() {
  local envs=(); while [ "$1" != -- ]; do envs+=("$1"); shift; done; shift
  rm -rf "${fixture:?}/home"; : > "$log"
  err=$(env PATH="$bin:$PATH" HOME="$fixture/home" CLAUDE_CODE_REMOTE= "${envs[@]}" "$helper" "$@" 2>&1 >/dev/null); rc=$?
}
installed() { ls "$fixture/home/.local/bin" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }

install -- faketool v1.2.3
check_rc "a matching checksum installs: exit 0" 0 "$rc"
check "the binary lands in ~/.local/bin and runs" "1.2.3" "$("$fixture/home/.local/bin/faketool" 2>&1)"
check "it fetched the host's asset and the checksums file from the tag" "https://github.com/owner/fake/releases/download/v1.2.3/faketool_1.2.3_linux_amd64.tar.gz
https://github.com/owner/fake/releases/download/v1.2.3/sums.txt" "$(sort "$log")"

install UNAME_S=Darwin UNAME_M=arm64 -- rawtool v1.2.3
check_rc "a raw binary asset, named by tag, OS and architecture, installs" 0 "$rc"
check "under the tool's own name" "rawtool" "$(installed)"

# Git Bash on Windows: the .zip asset, the binary named <tool>.exe inside it,
# and a checksums line in binary mode (`*<asset>`).
if command -v zip >/dev/null && command -v unzip >/dev/null; then
  cp "$fixture/pkg/faketool" "$fixture/pkg/faketool.exe"
  (cd "$fixture/pkg" && zip -q "$d/faketool_1.2.3_windows_amd64.zip" faketool.exe)
  cp "$d/sums.txt" "$fixture/sums.unix"
  echo "$(sha "$d/faketool_1.2.3_windows_amd64.zip") *faketool_1.2.3_windows_amd64.zip" >> "$d/sums.txt"
  install UNAME_S=MINGW64_NT-10.0 -- faketool v1.2.3
  check_rc "on Git Bash the .zip asset installs" 0 "$rc"
  check "as <tool>.exe" "faketool.exe" "$(installed)"
  cp "$fixture/sums.unix" "$d/sums.txt"
else
  skipped "the Windows .zip asset: no zip or unzip on this host"
fi

cp "$d/faketool_1.2.3_linux_amd64.tar.gz" "$fixture/good.tgz"
printf 'corrupt' >> "$d/faketool_1.2.3_linux_amd64.tar.gz"
install -- faketool v1.2.3
check_rc "a checksum mismatch exits non-zero" 1 "$rc"
check "and installs nothing" "" "$(installed)"
check "and says so on stderr" "install-release: faketool_1.2.3_linux_amd64.tar.gz: checksum mismatch" "$err"
cp "$fixture/good.tgz" "$d/faketool_1.2.3_linux_amd64.tar.gz"

install UNAME_M=aarch64 -- faketool v1.2.3
check_rc "an asset the release lacks exits non-zero" 1 "$rc"
check "and installs nothing" "" "$(installed)"

grep -v linux_amd64 "$d/sums.txt" > "$fixture/sums" && cp "$d/sums.txt" "$fixture/sums.full" && cp "$fixture/sums" "$d/sums.txt"
install -- faketool v1.2.3
check_rc "an asset missing from the checksums file exits non-zero" 1 "$rc"
check "and installs nothing" "" "$(installed)"
cp "$fixture/sums.full" "$d/sums.txt"

install CLAUDE_CODE_REMOTE=true -- faketool v1.2.3
check_rc "a cloud session exits non-zero" 1 "$rc"
check "without a download, since the cloud network blocks release assets" "" "$(cat "$log")$(installed)"

install -- f.ketool v1.2.3
check_rc "a tool name is matched exactly, never as a pattern over another row" 1 "$rc"
check "so nothing installs" "" "$(installed)"

install -- othertool v1.0.0
check_rc "a tool with no release row exits non-zero" 1 "$rc"
check "naming the tool" "install-release: othertool: no release row in .claude/hooks/install-release.sh" "$err"

# The row reference/cloud.md gives a `go install` tool, as written there, with
# its tool renamed to the fixture's. go is a stub that logs; with no go on PATH
# the row runs the helper, the repo's copy at .claude/hooks/.
row=$(sed -n 's/.*(`\(actionlint|[^`]*install-release.sh[^`]*\)`).*/\1/p' skills/setup-harness/reference/cloud.md)
check "cloud.md gives the go-or-release row" 1 "$(printf '%s\n' "$row" | grep -c .)"
row=${row//actionlint/faketool}; row=${row//<version>/v1.2.3}; row=${row//<done test>/test -x \"\$HOME/.local/bin/faketool\"}
setup=$fixture/repo/.claude/hooks/cloud-setup.sh
git -C "$fixture/repo" init -q
awk -v cfg="STEPS='$row'" '
  /^# >>> setup-harness/ { print; print cfg; skip = 1; next }
  /^# <<< setup-harness/ { skip = 0 }
  !skip' skills/setup-harness/templates/cloud-setup.sh > "$setup"
chmod +x "$setup"
nogo=$fixture/nogo; mkdir -p "$nogo"
for t in bash sh env cat cp cut sed tr tar gzip mktemp mkdir mv rm chmod sha256sum dirname git grep awk; do
  p=$(command -v "$t") && ln -s "$p" "$nogo/$t"
done
cp "$bin/curl" "$bin/uname" "$nogo/"
setup_run() { # <remote> <extra PATH dir>: sets out
  rm -rf "${fixture:?}/home"; : > "$log"
  out=$(cd "$fixture" && env -i PATH="$fixture/home/.local/bin:$2:$nogo" HOME="$fixture/home" CLAUDE_CODE_REMOTE="$1" "$setup" --local 2>/dev/null)
}
setup_run '' ''
check "with no Go, --local installs from the release" "harness cloud setup: ok" "$out"
check "having fetched the asset" "2" "$(wc -l < "$log" | tr -d ' ')"
gobin=$fixture/gobin; mkdir -p "$gobin"
printf '#!/bin/sh\necho "go $*" >> "%s"\nmkdir -p "$GOBIN"; cp "%s" "$GOBIN/faketool"\n' "$log" "$fixture/pkg/faketool" > "$gobin/go"; chmod +x "$gobin/go"
setup_run '' "$gobin"
check "with Go, the row takes the go install route" "harness cloud setup: ok
go install github.com/rhysd/faketool/cmd/faketool@v1.2.3" "$out
$(cat "$log")"
setup_run true ''
check "in a cloud session with no Go, the row fails" "harness cloud setup: FAILED faketool" "$out"
check "without a release download" "" "$(cat "$log")"

if real=$(command -v shellcheck); then
  "$real" "$helper" >/dev/null 2>&1; rc=$?
  check_rc "the filled helper passes ShellCheck at default severity" 0 "$rc"
fi

finish
