#!/usr/bin/env bash
# update-skills' heads mechanic: each upstream skill's head, folder-aware, read
# from GitHub's public REST API with curl. A fake `curl` in front of PATH
# answers from fixtures keyed by URL and logs each one, so the requests the
# mechanic sends are asserted and nothing reaches the network.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

heads=skills/update-skills/scripts/heads.sh
usage='usage: heads <checkout> [--skip-source <owner/repo>]...'
A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; H=1111111111111111111111111111111111111111
X=2222222222222222222222222222222222222222

tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT

out=$(bash "$heads" --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage" "$usage" "$(sed -n 1p <<<"$out")"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
check "--help writes nothing on stderr" "" "$(cat "$tmp/err")"
out=$(bash "$heads" 2>/dev/null); rc=$?
check "a bare call answers its usage line" "$usage" "$(jq -r .error <<<"$out")"
check_rc "a bare call exits 2" 2 "$rc"

# The fake: the URL is the last argument; its fixture is the URL's path under
# api.github.com with `/` read as `_`. No fixture is a failed request, as
# `curl -f` answers a 404.
mkdir -p "$tmp/bin" "$tmp/fix"
cat > "$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
for url; do :; done
printf '%s\n' "$url" >> "$FAKE_CURL_LOG"
printf '%s\n' "$*" >> "$FAKE_CURL_LOG.args"
# A config read from stdin (`-K -`) is how the token travels; log it.
case " $* " in *" -K - "*) cat >> "$FAKE_CURL_LOG.stdin" ;; esac
f=$FAKE_CURL_FIX/$(printf '%s' "${url#https://api.github.com/}" | tr '/' '_')
[ -f "$f" ] || exit 22
cat "$f"
EOF
chmod +x "$tmp/bin/curl"
# A retry waits between attempts; the fake sleep keeps the test from doing so.
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/sleep"; chmod +x "$tmp/bin/sleep"
export FAKE_CURL_LOG=$tmp/log FAKE_CURL_FIX=$tmp/fix PATH="$tmp/bin:$PATH"
fix() { printf '%s' "$2" > "$tmp/fix/$(printf '%s' "$1" | tr '/' '_')"; }

repo=$tmp/repo
mkdir -p "$repo/.claude/skills/ship-run" "$repo/.claude/skills/setup-skills"
# setup-skills composes code-review a second time, at a pin the first entry
# overrides, and grilling unpinned, which is no pin at all.
printf -- '---\nname: ship\nmetadata:\n  composes: o/r#%s:tdd o/r#%s:code-review o/r#%s:find-docs\n---\n' "$A" "$A" "$H" > "$repo/.claude/skills/ship-run/SKILL.md"
printf -- '---\nname: setup-skills\nmetadata:\n  composes: o/r#%s:code-review o/r:grilling\n---\n' "$X" > "$repo/.claude/skills/setup-skills/SKILL.md"
jq -n --arg a "$A" '{version: 1, skills: {
  ship: {source: "gharib89/skills", sourceType: "github", skillPath: "skills/ship-run/SKILL.md"},
  tdd: {source: "o/r", ref: $a, sourceType: "github", skillPath: "skills/engineering/tdd/SKILL.md"},
  "code-review": {source: "o/r", sourceType: "github", skillPath: "skills/engineering/code-review/SKILL.md"},
  "find-docs": {source: "o/r", ref: $a, sourceType: "github", skillPath: "skills/find-docs/SKILL.md"},
  grilling: {source: "o/r", ref: $a, sourceType: "github", skillPath: "skills/grilling/SKILL.md"},
  research: {source: "o/r", sourceType: "github", skillPath: "skills/research/SKILL.md"},
  solo: {source: "p/q", ref: $a, sourceType: "github", skillPath: "SKILL.md"},
  wide: {source: "w/w", ref: $a, sourceType: "github", skillPath: "skills/wide/SKILL.md"},
  far: {source: "z/z", sourceType: "github", skillPath: "skills/far/SKILL.md"},
  mine: {source: "./local", sourceType: "local"}}}' > "$repo/skills-lock.json"

fix "repos/o/r/commits/HEAD" '{"sha": "'$H'"}'
# Between A and HEAD, tdd's folder changed, and a folder whose name only starts
# with code-review's did; code-review's own and grilling's did not.
fix "repos/o/r/compare/$A...$H" '{"files": [{"filename": "skills/engineering/tdd/SKILL.md"}, {"filename": "skills/engineering/code-review-extra/SKILL.md"}]}'
# A skill at the repo root owns the whole repo, so any changed file moves it.
fix "repos/p/q/commits/HEAD" '{"sha": "'$H'"}'
fix "repos/p/q/compare/$A...$H" '{"files": [{"filename": "README.md"}]}'
# A compare lists 300 files at most, so a full list cannot show a folder
# unchanged. z/z answers nothing.
fix "repos/w/w/commits/HEAD" '{"sha": "'$H'"}'
fix "repos/w/w/compare/$A...$H" "$(jq -cn '{files: [range(300) | {filename: "other/\(.)"}]}')"

# Each source with a skill about to move has its tree read once, for deletions.
tree() { jq -cn --argjson t "$1" '{truncated: $t, tree: [$ARGS.positional[] | {path: .}]}' --args "${@:2}"; }
fix "repos/o/r/git/trees/$H?recursive=1" "$(tree false skills/engineering/tdd/SKILL.md skills/research/SKILL.md)"
fix "repos/w/w/git/trees/$H?recursive=1" "$(tree false skills/wide/SKILL.md)"

out=$(bash "$heads" "$repo" 2>"$tmp/err"); rc=$?
check_rc "heads exits 0 with one upstream unreachable" 0 "$rc"
check "a skill whose folder changed since its base is at HEAD; one unchanged stays at its base; one with no base is at HEAD" \
  '{"code-review":"'$A'","find-docs":"'$H'","grilling":"'$A'","research":"'$H'","solo":"'$H'","tdd":"'$H'","wide":"'$H'"}' "$(jq -cS .heads <<<"$out")"
check "an unreachable upstream is a row naming its skill and the request, not a head" \
  '[{"skill":"far","error":"cannot read https://api.github.com/repos/z/z/commits/HEAD"}]' "$(jq -c .unreachable <<<"$out")"
check "the first composes pin, not a later one or the lock's ref, is a composed skill's base; a source-repo or local entry is never asked for" \
  "https://api.github.com/repos/o/r/commits/HEAD
https://api.github.com/repos/o/r/compare/$A...$H
https://api.github.com/repos/o/r/git/trees/$H?recursive=1
https://api.github.com/repos/p/q/commits/HEAD
https://api.github.com/repos/p/q/compare/$A...$H
https://api.github.com/repos/w/w/commits/HEAD
https://api.github.com/repos/w/w/compare/$A...$H
https://api.github.com/repos/w/w/git/trees/$H?recursive=1
https://api.github.com/repos/z/z/commits/HEAD" "$(sort -u "$tmp/log")"
check "every request is time-bounded, so a stalled upstream fails into an unreachable row rather than hanging" \
  0 "$(grep -vc -- '--connect-timeout 10 --max-time 30' "$tmp/log.args")"
check "each upstream's HEAD is asked for once" 1 "$(grep -c 'repos/o/r/commits/HEAD' "$tmp/log")"

check "a source's tree is read once for all its skills" 1 "$(grep -c 'repos/o/r/git/trees' "$tmp/log")"
check "no folder gone, no deleted row" '[]' "$(jq -c .deleted <<<"$out")"

# A skill whose folder is gone at HEAD is a deleted row with no head, whether it
# had a base (dropped, renamed) or none (nobase); one moved under the same
# folder name keeps its head, and so does one in a truncated tree (cut).
# pinned is composed by a source-repo skill other than Ship and setup-skills.
del=$tmp/del; mkdir -p "$del/.claude/skills/setup-project"
printf -- '---\nname: setup-project\nmetadata:\n  composes: d/d#%s:pinned\n---\n' "$A" > "$del/.claude/skills/setup-project/SKILL.md"
jq -n --arg a "$A" --arg x "$X" 'def e($s; $r; $p): {source: $s, ref: $r, sourceType: "github", skillPath: $p};
  {version: 1, skills: {"setup-project": {source: "Gharib89/skills", sourceType: "github"},
  dropped: e("d/d"; $a; "skills/dropped/SKILL.md"), renamed: e("d/d"; $a; "skills/renamed/SKILL.md"),
  nobase: e("d/d"; null; "skills/nobase/SKILL.md"), moved: e("d/d"; $a; "skills/moved/SKILL.md"),
  pinned: e("d/d"; $x; "skills/pinned/SKILL.md"), cut: e("t/t"; null; "skills/cut/SKILL.md")}}' > "$del/skills-lock.json"
fix "repos/d/d/commits/HEAD" '{"sha": "'$H'"}'
fix "repos/t/t/commits/HEAD" '{"sha": "'$H'"}'
fix "repos/d/d/compare/$A...$H" '{"files": [{"filename": "skills/dropped/SKILL.md", "status": "removed"},
  {"filename": "skills/other/SKILL.md", "previous_filename": "skills/renamed/SKILL.md", "status": "renamed"},
  {"filename": "skills/eng/moved/SKILL.md", "previous_filename": "skills/moved/SKILL.md", "status": "renamed"}]}'
fix "repos/d/d/git/trees/$H?recursive=1" "$(tree false skills/other/SKILL.md skills/eng/moved/SKILL.md skills/pinned/SKILL.md)"
fix "repos/t/t/git/trees/$H?recursive=1" "$(tree true README.md)"
out=$(bash "$heads" "$del" 2>/dev/null); rc=$?
check_rc "a deleted skill exits 0" 0 "$rc"
check "a folder gone at HEAD is a deleted row" \
  '[{"skill":"dropped","head":"'$H'"},{"skill":"nobase","head":"'$H'"},{"skill":"renamed","head":"'$H'"}]' "$(jq -c .deleted <<<"$out")"
check "a deleted skill has no head; a moved or uncheckable one keeps it; setup-project's pin is a base" \
  '{"cut":"'$H'","moved":"'$H'","pinned":"'$A'"}' "$(jq -cS .heads <<<"$out")"
rm -f "$tmp"/log*

# The token is an Authorization header on curl's stdin as a config, never on
# argv, where any user on the host reads it from /proc/<pid>/cmdline; with no
# token, no header and no stdin config at all.
rm -f "$tmp"/log*
GH_TOKEN=tok-secret-123 GITHUB_TOKEN='' bash "$heads" "$repo" >/dev/null 2>&1
check "a set token is on no curl argv" 0 "$(grep -c 'tok-secret-123' "$tmp/log.args")"
check "a set token reaches curl as a config on stdin" \
  'header = "Authorization: Bearer tok-secret-123"' "$(sort -u "$tmp/log.stdin" 2>/dev/null)"
rm -f "$tmp"/log*
env -u GH_TOKEN -u GITHUB_TOKEN bash "$heads" "$repo" >/dev/null 2>&1
check "with no token, no argv names an Authorization header or a config" 0 "$(grep -cE 'Authorization|-K' "$tmp/log.args")"
check "with no token, curl gets no stdin config" "" "$(cat "$tmp/log.stdin" 2>/dev/null)"

# --skip-source leaves an upstream unread: its skills are neither a head nor an
# unreachable row, so the plan never moves them. Repeatable.
rm -f "$tmp"/log*
out=$(bash "$heads" "$repo" --skip-source w/w --skip-source z/z 2>/dev/null); rc=$?
check_rc "skipping two sources exits 0" 0 "$rc"
check "a skipped source's skills have no head" \
  '{"code-review":"'$A'","find-docs":"'$H'","grilling":"'$A'","research":"'$H'","solo":"'$H'","tdd":"'$H'"}' "$(jq -cS .heads <<<"$out")"
check "a skipped source's skills are no unreachable row" '[]' "$(jq -c .unreachable <<<"$out")"
check "a skipped source is never asked for" 0 "$(grep -cE 'repos/(w/w|z/z)/' "$tmp/log")"
out=$(bash "$heads" "$repo" --skip-source 2>/dev/null); rc=$?
check_rc "--skip-source with no value exits 2" 2 "$rc"
out=$(bash "$heads" "$repo" --other 2>/dev/null); rc=$?
check_rc "an unknown flag exits 2" 2 "$rc"
# A malformed or unmatched value would silently skip nothing, so it refuses.
for bad in invalid 'a b/c' a/b/c /r o/ 'o/r '; do
  out=$(bash "$heads" "$repo" --skip-source "$bad" 2>/dev/null); rc=$?
  check_rc "--skip-source '$bad', no owner/repo, exits 2" 2 "$rc"
  check "--skip-source '$bad' is refused by the usage check" "$usage" "$(jq -r .error <<<"$out")"
done
rm -f "$tmp"/log*
out=$(bash "$heads" "$repo" --skip-source w/ww 2>/dev/null); rc=$?
check_rc "--skip-source naming no lock source exits 2" 2 "$rc"
check "that refusal names the value" "--skip-source matches no lock source: w/ww" "$(jq -r .error <<<"$out")"
check "that refusal reads nothing" "" "$(cat "$tmp/log" 2>/dev/null)"

# A GET that fails is tried again: a flaky route must not empty `heads`. A curl
# that fails the first attempts at each URL, then answers, gives the same result.
real_curl=$tmp/bin/curl; mv "$real_curl" "$tmp/curl.real"
cat > "$real_curl" <<'EOF'
#!/usr/bin/env bash
for url; do :; done
n=$FAKE_CURL_LOG.tries.$(printf '%s' "$url" | tr '/:' '__')
echo x >> "$n"
[ "$(wc -l < "$n")" -gt "${FAKE_CURL_FLAKY:-0}" ] || exit 28
exec "$(dirname "$0")/../curl.real" "$@"
EOF
chmod +x "$real_curl"
rm -f "$tmp"/log*
out=$(FAKE_CURL_FLAKY=1 bash "$heads" "$repo" 2>/dev/null); rc=$?
check_rc "a first attempt that fails at every URL still exits 0" 0 "$rc"
check "the retried reads give the same heads" \
  '{"code-review":"'$A'","find-docs":"'$H'","grilling":"'$A'","research":"'$H'","solo":"'$H'","tdd":"'$H'","wide":"'$H'"}' "$(jq -cS .heads <<<"$out")"
rm -f "$tmp"/log*
FAKE_CURL_FLAKY=99 bash "$heads" "$repo" >/dev/null 2>&1
check "a read that never answers is tried three times, not forever" \
  3 "$(wc -l < "$tmp/log.tries.https___api.github.com_repos_z_z_commits_HEAD" | tr -d ' ')"

# When no upstream answers there is nothing to plan against: the exit says so,
# with the count, where a clean exit 0 over an empty `heads` would read as "no
# drift".
one=$tmp/one; mkdir -p "$one"
jq -n --arg a "$A" '{version: 1, skills: {
  tdd: {source: "o/r", ref: $a, sourceType: "github", skillPath: "skills/tdd/SKILL.md"},
  far: {source: "z/z", sourceType: "github", skillPath: "skills/far/SKILL.md"}}}' > "$one/skills-lock.json"
rm -f "$tmp"/log*
out=$(FAKE_CURL_FLAKY=99 bash "$heads" "$one" 2>"$tmp/err"); rc=$?
check_rc "every upstream read failing exits 1" 1 "$rc"
check "the exit names the count on stderr" \
  "every upstream read failed: 2 skills unreachable" "$(cat "$tmp/err")"
check "stdout still carries the unreachable rows" 2 "$(jq '.unreachable | length' <<<"$out")"
rm -f "$tmp"/log*
out=$(FAKE_CURL_FLAKY=1 bash "$heads" "$one" 2>/dev/null); rc=$?
check_rc "every read answering on its second attempt keeps exit 0" 0 "$rc"
# The skip happens before the reads, so a skipped source that would have
# answered cannot hide that every kept one failed.
rm -f "$tmp"/log*
out=$(FAKE_CURL_FLAKY=99 bash "$heads" "$one" --skip-source o/r 2>"$tmp/err"); rc=$?
check_rc "every kept upstream failing exits 1 with the rest skipped" 1 "$rc"
check "that exit counts only the kept skills" "every upstream read failed: 1 skills unreachable" "$(cat "$tmp/err")"

echo '[' > "$repo/skills-lock.json"
out=$(bash "$heads" "$repo" 2>/dev/null); rc=$?
check_rc "an unreadable lock exits 1" 1 "$rc"
check "an unreadable lock names it" "cannot read lock: $repo/skills-lock.json" "$(jq -r .error <<<"$out")"

finish
