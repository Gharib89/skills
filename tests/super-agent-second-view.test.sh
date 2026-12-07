#!/usr/bin/env bash
# super-agent's `second-view run` (#1393), driven through its command line over fake `claude`,
# `codex`, `grok` and `gh` binaries on a bare PATH (tests/super-agent-second-view-lib.sh): two readers
# that cannot see each other, a merge answer that must hold every id exactly once, and one comment.
# The reader choice, the fallback and the trial: tests/super-agent-second-view-readers.test.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-route-lib.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
# XDG_CONFIG_HOME: status reads the default fleet file under it, never the machine's own
export SA_FAKE=$tmp/fake XDG_CONFIG_HOME=$tmp/config
source tests/super-agent-second-view-lib.sh
sv_install
git init -q "$repo" && git -C "$repo" -c user.email=a@b -c user.name=n commit -q --allow-empty -m init || exit 2
# a recording `timeout`, so the bound each text job runs under can be read back
mv "$tmp/tools/timeout" "$tmp/tools/timeout.real" || exit 2
printf '#!/bin/sh\necho "$1" >> "$SA_FAKE/timeout.args"\nexec "%s" "$@"\n' "$tmp/tools/timeout.real" > "$tmp/tools/timeout" && chmod +x "$tmp/tools/timeout" || exit 2

# --- no reader sees another reader's answer, and none can write -----------------------------------
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
out=$(RUN --on acme/widgets#4); rc=$?
check_rc "a view that merges exits 0" 0 "$rc"
check "claude's prompt holds the brief and the document, and none of codex's answer" "1 1 0" \
  "$(f=$SA_FAKE/claude.1.prompt; echo "$(grep -c 'Say what is wrong' "$f") $(grep -c 'Document: ADR 0009' "$f") $(grep -c 'beta' "$f")")"
check "codex's reader prompt holds none of claude's answer" "1 0" "$(f=$SA_FAKE/codex.1.prompt; echo "$(grep -c 'the cache key drops the tenant' "$f") $(grep -c 'alpha' "$f")")"
check "the merge prompt carries the ids and the points but no vendor name" "Read A Read B 0" \
  "$(f=$SA_FAKE/codex.2.prompt; echo "$(grep -o 'Read A' "$f" | head -1) $(grep -o 'Read B' "$f" | head -1) $(grep -ci 'claude\|codex' "$f")")"
check "each reader ran in its own scratch directory" 1 "$([ "$(head -1 "$SA_FAKE/claude.runs" | cut -d'|' -f2)" != "$(head -1 "$SA_FAKE/codex.runs" | cut -d'|' -f2)" ] && echo 1 || echo 0)"
if [ "$(id -u)" -ne 0 ]; then
  check "and neither could write there" "readonly readonly" "$(echo "$(head -1 "$SA_FAKE/claude.runs" | cut -d'|' -f3) $(head -1 "$SA_FAKE/codex.runs" | cut -d'|' -f3)")"
else
  skipped "and neither could write there"
fi
check "the readers ran once each, the merge once" "1 2" "$(echo "$(grep -c '^read' "$SA_FAKE/claude.runs") $(cat "$SA_FAKE"/codex.runs | wc -l | tr -d ' ')")"
check "the merge, like each read, runs under the 900 s bound" 3 "$(grep -cx 900 "$SA_FAKE/timeout.args")"
check "the merge prompt says it needs no file or tool" 1 "$(grep -c 'open no file and run no tool' "$SA_FAKE/codex.2.prompt")"

# --- the merge answer is checked: every id exactly once ---------------------------------------------
bad() { # <case> <merge answer> <reason fragment>
  sv_reset; printf '%s\n' "$2" > "$SA_FAKE/codex.merge"
  out=$(RUN --on acme/widgets#4 2>/dev/null); rc=$?
  check_rc "$1 exits 1" 1 "$rc"
  check "$1 is a failed line naming why" "failed 1" "$(tail -1 "$table" | jq -r '.event') $(tail -1 "$table" | jq -r .reason | grep -c -F "$3")"
  check "$1 posts no comment" no "$([ -f "$comments" ] && echo yes || echo no)"
  check "$1 keeps its files" 1 "$(sv_failed_dirs)"
  check "$1 records no view and no ledger entry" "0 0" "$(echo "$(grep -c '"view"' "$table") $(jq '.entries | length' "$led" 2>/dev/null || echo 0)")"
}
bad "a merge answer that drops an id" '{"shared": [["A1","B1"]], "only": {"A": ["A2"]}, "disagree": [["A3"]]}' "dropped B2"
bad "one that repeats an id" '{"shared": [["A1","B1"]], "only": {"A": ["A2","A1"]}, "disagree": [["A3","B2"]]}' "repeated A1"
bad "one that invents an id" '{"shared": [["A1","B1"]], "only": {"A": ["A2","A9"]}, "disagree": [["A3","B2"]]}' "invented A9"
bad "one that lists another read's id under a letter" '{"shared": [["A1","B1"]], "only": {"A": ["A2","B2"]}, "disagree": [["A3"]]}' "an only list holds"
bad "one whose shared group holds a single read" '{"shared": [["A1","A2"]], "only": {"B": ["B1"]}, "disagree": [["A3","B2"]]}' "a group holds one read"
bad "an answer with no JSON in it" 'I could not group these.' "wrong shape"
bad "an answer of the wrong shape" '{"shared": "A1"}' "wrong shape"

# --- a complete answer posts one comment with the vendors named -----------------------------------------
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
out=$(RUN --on acme/widgets#4); rc=$?
check_rc "a complete merge exits 0" 0 "$rc"
body=$(jq -r '.[0].body' "$comments")
check "it posts exactly one comment" 1 "$(jq length "$comments")"
check "the comment has the sections with the vendors' names" "1 1 1 1 1" \
  "$(echo "$(grep -c '^## Second view: ADR 0009' <<<"$body") $(grep -c '^### Both raised' <<<"$body") $(grep -c '^### Only Claude' <<<"$body") $(grep -c '^### Only Codex' <<<"$body") $(grep -c '^### They disagree' <<<"$body")")"
check "an item is its id and its text, a group joined" "- **A1** alpha one (a.md) / **B1** beta one (b.md)" "$(grep '^- \*\*A1' <<<"$body")"
check "an empty section reads None." "None." "$(sed -n '/^### Only Codex/,/^###/p' <<<"$body" | grep -c '^None\.' | sed 's/1/None./')"
check "the raw reads sit in a details block" "1 1" "$(echo "$(grep -c '<details><summary>Raw reads</summary>' <<<"$body") $(grep -c '</details>' <<<"$body")")"
check "the answer names the view, its place and the counts" '{"view":1,"key":"acme/widgets:docs/adr/0009-x.md","where":"https://github.com/acme/widgets/issues/4#issuecomment-1001","one_view":null,"points":{"shared":1,"only_A":1,"only_B":0,"disagree":1},"trial":true}' "$(jq -c . <<<"$out")"
check "the view line holds the readers, the ids and the section of each" "Claude claude claude-opus-5-5 Codex codex gpt-6.2-astra shared only_A disagree" \
  "$(tail -1 "$table" | jq -r '[.readers.A.vendor, .readers.A.instance, .readers.A.model, .readers.B.vendor, .readers.B.instance, .readers.B.model, .ids.B1, .ids.A2, .ids.B2] | join(" ")')"
check "the files are beside the ledger" "1 1 1 1" "$(cd "$state/second-views/1" && echo "$(ls A.json | wc -l) $(ls B.json | wc -l) $(ls comparison.md | wc -l) $(ls input.txt | wc -l)" | tr -s ' ')"
check "status prints the ledger entry once under Finished" 1 "$(bash "$s/status.sh" --ledger "$led" | jq -r .block | grep -c '^Finished (1): task:second-view-1: Second view on ADR 0009: 3 points https://github.com/acme/widgets/issues/4#issuecomment-1001')"
check "and not on the next block" "" "$(bash "$s/status.sh" --ledger "$led" | jq -r .block | grep '^Finished')"
check "without --on the comparison is the file, and its path the place" "$state/second-views/2/comparison.md" "$(RUN | jq -r .where)"


# --- after the comment posts, a failed write or a missing URL says the comment is up --------------
# a read-only state directory stops no root, so these two skip there
if [ "$(id -u)" -ne 0 ]; then
  sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
  printf 'chmod a-w %q\n' "$state" > "$SA_FAKE/on-post"
  out=$(RUN --on acme/widgets#4 2>/dev/null); rc=$?; chmod u+w "$state"
  check_rc "a table line that cannot be written after the post exits 1" 1 "$rc"
  check "its error says the view is posted, and the comment is up" "1 1" "$(echo "$(jq -r .error <<<"$out" | grep -c 'is posted') $(jq length "$comments")")"
else
  skipped "a table line that cannot be written after the post exits 1"
  skipped "its error says the view is posted, and the comment is up"
fi
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
mv "$tmp/bin/gh" "$tmp/bin/gh.real" || exit 2
printf '#!/usr/bin/env bash\n"%s" "$@" | jq -c "del(.html_url?)"\n' "$tmp/bin/gh.real" > "$tmp/bin/gh" && chmod +x "$tmp/bin/gh" || exit 2
out=$(RUN --on acme/widgets#4 2>/dev/null); rc=$?; mv "$tmp/bin/gh.real" "$tmp/bin/gh"
check_rc "a posted comment that answered no URL exits 1" 1 "$rc"
check "its error says the comment is posted" 1 "$(jq -r .error <<<"$out" | grep -c 'is posted')"

# --- a failed POST is read back before it is called not posted (a 5xx can hide a create) ---------
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"; date -u -d "@$now" +%Y-%m-%dT%H:%M:%SZ > "$SA_FAKE/now"
mv "$tmp/bin/gh" "$tmp/bin/gh.real" || exit 2
printf '#!/usr/bin/env bash\n"%s" "$@"; case " $* " in *" POST "*) echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1 ;; esac\n' "$tmp/bin/gh.real" > "$tmp/bin/gh" && chmod +x "$tmp/bin/gh" || exit 2
out=$(RUN --on acme/widgets#4 2>/dev/null); rc=$?; mv "$tmp/bin/gh.real" "$tmp/bin/gh"
check_rc "a POST that landed but answered 502 is found on the read-back and the view settles" 0 "$rc"
check "with the one comment's URL as its place" "https://github.com/acme/widgets/issues/4#issuecomment-1001 1" "$(jq -r .where <<<"$out") $(jq length "$comments")"
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"; date -u -d "@$now" +%Y-%m-%dT%H:%M:%SZ > "$SA_FAKE/now"; echo "[]" > "$comments"; sa_gh_fail issues/4/comments 1
out=$(RUN --on acme/widgets#4 2>/dev/null); rc=$?
check_rc "a POST that failed and left no comment exits 1" 1 "$rc"
check "and says it was not posted" 1 "$(jq -r .error <<<"$out" | grep -c 'was not posted')"
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"; sa_gh_fail issues/4/comments 2
out=$(RUN --on acme/widgets#4 2>/dev/null); rc=$?
check_rc "a POST whose read-back fails too exits 1" 1 "$rc"
check "and says the comment may be posted, never that it was not" "1 0" "$(echo "$(jq -r .error <<<"$out" | grep -c 'may be posted') $(jq -r .error <<<"$out" | grep -c 'not posted')")"

# --- a quota read the reader pick cannot judge is tooling, never "no claude reader" ---------------
sv_reset; printf '%s\n' '{"at":"2026-11-06T12:00:00Z","providers":{"claude":"x"}}' > "$tmp/q.json"
out=$(RUN 2>/dev/null); rc=$?
check_rc "an unjudgeable quota read exits 2" 2 "$rc"
check "and names no missing reader" 0 "$(jq -r .error <<<"$out" | grep -c 'no claude reader')"
finish
