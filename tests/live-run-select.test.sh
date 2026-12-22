#!/usr/bin/env bash
# scripts/live-run-select.sh: the live-run paths each change to Ship's prose
# takes, over a scratch checkout of Ship's own files, and its map against this
# repo's reference folder and the paths scripts/live-run-ship.sh accepts.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
src=$tmp/src ref=skills/ship-run/reference
g() { git -C "$src" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
mkdir -p "$src/skills" && cp -r skills/ship-run "$src/skills/" && git init -q -b main "$src" \
  && g add -A && g commit -q -m base && g update-ref refs/remotes/origin/main HEAD \
  && g symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main || exit 2
full=happy,ambiguous,defect,red,merge-policy,compaction,no-issue,head-moved,reviewer-outage,skipped-self-review

select_paths() { # <changed file>...: the paths for a commit touching them, then the exit code
  local f
  g reset -q --hard origin/main; g clean -qfd
  for f; do echo changed >> "$src/$f"; done
  g add -A; g commit -q --allow-empty -m change
  scripts/live-run-select.sh "$src" 2>/dev/null; echo "rc=$?"
}
refusal() { # <command>...: its stdout, which a refusal leaves empty, its last stderr line and exit code
  local out rc
  out=$("$@" 2>"$tmp/err"); rc=$?
  echo "$out$(tail -n1 "$tmp/err") rc=$rc"
}
check "an audit reference edit runs the audit path alone" 'audit
rc=0' "$(select_paths $ref/audit.md)"
check "several mapped files run the union of their paths, each once" 'happy,defect,red,merge-policy
rc=0' "$(select_paths $ref/implement.md $ref/isolate.md $ref/spec-gaps.md)"
check "SKILL.md runs the driver's whole default set" "$full
rc=0" "$(select_paths skills/ship-run/SKILL.md)"
check "a reference file the map does not name runs it too" "$full
rc=0" "$(select_paths $ref/brand-new.md)"
check "a path outside the default set is added to it" "$full,audit
rc=0" "$(select_paths skills/ship-run/SKILL.md $ref/audit.md)"
check "a change to no Ship prose needs no live run" 'rc=1' "$(select_paths skills/ship-run/scripts/merge.sh)"

select_paths >/dev/null
g mv $ref/audit.md $ref/audit-run.md; g commit -q -m rename
check "a renamed file counts under both names" "$full,audit" "$(scripts/live-run-select.sh "$src")"
g reset -q --hard origin/main; echo changed >> "$src/$ref/rework.md"
check "an uncommitted edit counts" stranger-thread "$(scripts/live-run-select.sh "$src")"
g reset -q --hard origin/main; echo new > "$src/$ref/untracked.md"
check "an untracked reference file counts" "$full" "$(scripts/live-run-select.sh "$src")"
g clean -qfd; g symbolic-ref --delete refs/remotes/origin/HEAD
check "an unreadable base is tooling, never an empty answer" \
  "cannot read what $src changed since origin/HEAD rc=2" "$(refusal scripts/live-run-select.sh "$src")"
check "no argument is a usage error" 'usage: scripts/live-run-select.sh <ship-source> rc=2' "$(refusal scripts/live-run-select.sh)"
g symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main; echo changed >> "$src/$ref/audit.md"
check "a folder inside the checkout is refused, never read as no change" "not the root of a ship source: $src/skills rc=2" \
  "$(refusal scripts/live-run-select.sh "$src/skills")"
mkdir "$src/.agents"; ln -s ../skills "$src/.agents/skills"
check "and so is one that reaches Ship through a link" "not the root of a ship source: $src/.agents rc=2" \
  "$(refusal scripts/live-run-select.sh "$src/.agents")"
mkdir "$tmp/judge"; cp scripts/live-run-select.sh "$tmp/judge/"; echo 'paths=$(other)' > "$tmp/judge/live-run-ship.sh"
check "a driver whose default set cannot be read is tooling" 'cannot read the default paths from live-run-ship.sh rc=2' \
  "$(refusal "$tmp/judge/live-run-select.sh" "$src")"

# The map itself, read from the script's heredoc.
map=$(sed -n "/<<'MAP'/,/^MAP\$/p" scripts/live-run-select.sh | sed '1d;$d')
missing() { # <map>: each mapped file this repo's reference folder lacks
  local f
  while read -r f _; do [ -f "$ref/$f" ] || echo "$f"; done <<<"$1"
}
check "the map was read" true "$([ "$(wc -l <<<"$map")" -gt 1 ] && echo true)"
check "every mapped file exists" "" "$(missing "$map")"
check "and a mapped file that is gone is named" gone.md "$(missing 'gone.md happy')"

# The driver itself says which paths it knows, before it reaches a host: every
# tool is a stub that fails, so a known path ends unavailable for another reason.
mkdir "$tmp/bin"
for t in gh claude npx; do printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/$t"; chmod +x "$tmp/bin/$t"; done
unknown() { # <map>: each path the driver does not know
  local p out
  for p in $(awk '{ print $2 }' <<<"$1" | tr ',' '\n' | sort -u); do
    out=$(PATH="$tmp/bin:$PATH" LIVE_RUN_RUNTIME=claude LIVE_RUN_PATHS=$p scripts/live-run-ship.sh . 2>/dev/null)
    case $(jq -r .reason <<<"$out") in
      "unknown path in LIVE_RUN_PATHS: $p") echo "$p" ;;
      "no gh token"*|"cannot clone "*) ;;
      *) echo "$p: unexpected answer: $out" ;;
    esac
  done
}
check "every mapped path is one the driver knows" "" "$(unknown "$map")"
check "and a path it does not know is named" bogus "$(unknown 'audit.md audit,bogus')"
finish
