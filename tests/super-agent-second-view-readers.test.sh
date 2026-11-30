#!/usr/bin/env bash
# super-agent's `second-view run` readers (#1393): which instance reads, grok standing in for a codex
# read that failed, one view only when no second read survives, a third reader, what each view spent,
# and when it counts in the trial. Over the fakes of tests/super-agent-second-view-lib.sh; the merge
# check and the comment: tests/super-agent-second-view.test.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-route-lib.sh
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
export SA_FAKE=$tmp/fake
source tests/super-agent-second-view-lib.sh
sv_install
git init -q "$repo" && git -C "$repo" -c user.email=a@b -c user.name=n commit -q --allow-empty -m init || exit 2
calls() { cat "$SA_FAKE/$1.runs" 2>/dev/null | grep -c "^$2"; }

# --- codex failing is replaced once by grok ----------------------------------------------------------------
sv_reset; echo 1 > "$SA_FAKE/codex.rc"
printf '%s\n' '{"shared": [["A1", "B1"]], "only": {"A": ["A2", "A3"]}, "disagree": []}' > "$SA_FAKE/codex.merge"
out=$(RUN --on acme/widgets#4); rc=$?
check_rc "a view with grok in codex's place exits 0" 0 "$rc"
check "grok read once, codex's read was tried once" "1 1" "$(echo "$(calls grok read) $(calls codex read)")"
check "reader B is grok in the view line, with no model" '["Grok","grok",null]' "$(tail -1 "$table" | jq -c '[.readers.B.vendor, .readers.B.instance, .readers.B.model]')"
check "and it is still a trial view" true "$(jq .trial <<<"$out")"
check "the codex instance that read first still shows in spent, beside grok's" "claude,codex,grok" "$(tail -1 "$table" | jq -r '.spent | keys | join(",")')"
check "the readers are not allowed git" "0 1" "$(echo "$(grep -c 'Bash(git:\*)' "$SA_FAKE/claude.args") $(grep -c 'Bash(ls:\*)' "$SA_FAKE/claude.args")")"
check "the comment names Grok" 1 "$(jq -r '.[0].body' "$comments" | grep -c '^Brief: critique. Readers: Claude (A), Grok (B)')"

# --- grok failing too leaves one view, outside the trial -----------------------------------------------------
sv_reset; echo 1 > "$SA_FAKE/codex.rc"; echo 1 > "$SA_FAKE/grok.rc"
out=$(RUN --on acme/widgets#4); rc=$?
check "the one-view result is the table's only line, marked out of the trial" '1 view false' "$(echo "$(wc -l < "$table") $(jq -r .event "$table") $(jq -r .trial "$table")")"
check_rc "claude's read alone still posts and exits 0" 0 "$rc"
check "grok was called once, and the merge never ran" "1 0" "$(echo "$(calls grok read) $(calls codex merge)")"
body=$(jq -r '.[0].body' "$comments")
check "the comment is headed One view only, naming why the other failed" 1 "$(grep -c '^One view only: Codex read failed: .*; Grok read failed' <<<"$body")"
check "it lists claude's points and the raw read" "1 1 2" "$(echo "$(grep -c '^- \*\*A1\*\* alpha one' <<<"$body") $(grep -c '<details>' <<<"$body") $(grep -c 'alpha three' <<<"$body")" | tr -s ' ')"
check "the answer says why and is not a trial view" "false" "$(jq .trial <<<"$out")"
check "one_view holds the reason" 1 "$(jq -r .one_view <<<"$out" | grep -c 'Grok read failed')"
check "the trial output holds no view and has not ended" '{"views":[],"ended":false}' "$(SV trial --ledger "$led" | jq -c .)"
check "so take records nothing for it" '{"recorded":false,"reason":"not in the trial"}' "$(SV take A1 --ledger "$led" | jq -c .)"
# the other reader failing alone: claude's read has no numbered point
sv_reset; printf 'I found nothing to say.\n' > "$SA_FAKE/claude.read"
out=$(RUN); check "a read with no numbered point is a failed read, the other stands alone" "Claude" "$(jq -r .one_view <<<"$out" | grep -o Claude | head -1)"
check "and its points are B's" 2 "$(jq '.points.only_B' <<<"$out")"
sv_reset; printf 'I found nothing.\n' > "$SA_FAKE/claude.read"; printf 'nor did I\n' > "$SA_FAKE/codex.read"; printf 'nothing\n' > "$SA_FAKE/grok.read"
out=$(RUN 2>/dev/null); rc=$?
check_rc "no read surviving exits 1" 1 "$rc"
check "and records a failed line" "failed" "$(tail -1 "$table" | jq -r .event)"
check "points: only the first 7 numbered lines count" 7 "$(sv_reset; printf '1. a\n2. b\n3. c\n4. d\n5. e\n6. f\n7. g\n8. h\n' > "$SA_FAKE/claude.read"; printf '1. b\n' > "$SA_FAKE/codex.read"
  printf '{"shared": [], "only": {"A": ["A1","A2","A3","A4","A5","A6","A7"], "B": ["B1"]}, "disagree": []}\n' > "$SA_FAKE/codex.merge"; RUN | jq '.points.only_A')"

# --- codex behind pace: grok stands in from the start --------------------------------------------------------------
sv_reset; sv_quota 0.9 0.2
printf '%s\n' '{"shared": [["A1", "B1"]], "only": {"A": ["A2", "A3"]}, "disagree": []}' > "$SA_FAKE/codex.merge"
RUN >/dev/null
check "codex behind pace does not read, grok does" "0 1" "$(echo "$(calls codex read) $(calls grok read)")"
sv_reset; sv_quota 0.9 0.9 0.05; sv_text_row claude claude-haiku-5-5; printf '%s\n' '{"shared": [["A1", "B1"]], "only": {"A": ["A2", "A3"]}, "disagree": []}' > "$SA_FAKE/claude.merge"; RUN >/dev/null
check "codex under its five-hour floor does not read either" "0 1" "$(echo "$(calls codex read) $(calls grok read)")"
sv_reset; quotas "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")"
out=$(RUN 2>/dev/null); rc=$?
check_rc "no claude instance exits 1" 1 "$rc"
check "and says so" "no claude reader" "$(jq -r .error <<<"$out")"
check "and no reader ran" "0" "$(sv_ran)"

sv_reset; quotas "$(inst claude claude 0.9 ok "$(bk "$(wk week 0.9 0.5)" "$(wk week-opus 0.02 0.5)")")" "$(inst codex codex 0.9 ok "$(bk "$(wk week 0.9 0.5)")")"
out=$(RUN 2>/dev/null); rc=$?
check_rc "a claude instance whose design model's family bucket is under the reserve exits 1" 1 "$rc"
check "and is no claude reader, though its week has headroom" "no claude reader 0" "$(jq -r .error <<<"$out") $(sv_ran)"

# --- a third reader ----------------------------------------------------------------------------------------------------------------
sv_reset
printf '%s\n' '{"shared": [["A1", "B1", "C1"]], "only": {"A": ["A2", "A3"]}, "disagree": [["B2", "A3"]]}' > "$SA_FAKE/codex.merge"
out=$(RUN --third grok 2>/dev/null); rc=$?
check "the third read is merged too, and a group of three reads allowed: ids repeated A3 fails" "1" "$rc"
printf '%s\n' '{"shared": [["A1", "B1", "C1"]], "only": {"A": ["A2"]}, "disagree": [["B2", "A3"]]}' > "$SA_FAKE/codex.merge"
out=$(RUN --third grok --on acme/widgets#4); rc=$?
check_rc "with every id once it posts" 0 "$rc"
check "three readers are no trial view" false "$(jq .trial <<<"$out")"
check "the comment says Raised by more than one" 1 "$(jq -r '.[0].body' "$comments" | grep -c '^### Raised by more than one')"
check "the merge prompt labels Read C" 1 "$(grep -c '^Read C:' "$SA_FAKE/codex.2.prompt")"

# --- a grok instance the owner set route false never stands in on its own ----------------------------------
grok_off() { jq '.providers.grok.route = false' "$tmp/fleet.json" > "$tmp/fleet.new" && mv "$tmp/fleet.new" "$tmp/fleet.json"; }
sv_reset; grok_off; echo 1 > "$SA_FAKE/codex.rc"
out=$(RUN --on acme/widgets#4); rc=$?
check_rc "with codex failing and grok route false, claude's read alone still posts" 0 "$rc"
check "grok is never called" 0 "$(calls grok read)"
check "one_view names the route false skip" 1 "$(jq -r .one_view <<<"$out" | grep -c 'Grok read failed: grok route false')"
sv_reset; grok_off; sv_quota 0.9 0.2
RUN >/dev/null
check "codex behind pace with grok route false: neither reads" "0 0" "$(echo "$(calls codex read) $(calls grok read)")"
sv_reset; grok_off
printf '%s\n' '{"shared": [["A1", "B1", "C1"]], "only": {"A": ["A2"]}, "disagree": [["B2", "A3"]]}' > "$SA_FAKE/codex.merge"
RUN --third grok --on acme/widgets#4 >/dev/null
check "the owner naming grok as --third still reads it" 1 "$(calls grok read)"

# --- a third reader never makes a trial view, even when it is the one that fails ----------------------------------------------
sv_reset; echo 1 > "$SA_FAKE/codex.rc"
printf '%s\n' '{"shared": [["A1", "B1"]], "only": {"A": ["A2", "A3"]}, "disagree": []}' > "$SA_FAKE/codex.merge"
out=$(RUN --third codex)
check "with codex failing for B and C, grok stands in for B and the view has two reads" "A,B" "$(tail -1 "$table" | jq -r '.readers | keys | join(",")')"
check "and is no trial view" false "$(jq .trial <<<"$out")"

# --- spend and the trial flag ---------------------------------------------------------------------------------------------------------
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
out=$(RUN)
check "spent is the weekly points each reader's quota lost" '{"claude":30,"codex":20}' "$(tail -1 "$table" | jq -c .spent)"
rm -f "$tmp/claude-quota.out"
RUN >/dev/null
check "with no read after the run an instance's spend is null" '{"claude":null,"codex":20}' "$(tail -1 "$table" | jq -c .spent)"
seed() { local n=1; while [ "$n" -le "$1" ]; do jq -cn --argjson n "$n" --arg at "$2" '{at: $at, event: "view", view: $n, key: "k\($n)", trial: true}'; n=$((n + 1)); done > "$table"; }
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
seed 7 2026-11-01T00:00:00Z
check "the 8th trial view is a trial view" true "$(RUN | jq .trial)"
check "the 9th is not" false "$(RUN | jq .trial)"
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
seed 1 "$(sv_ago 3628800)"
check "a view 6 weeks after the first trial view is not a trial view" false "$(RUN | jq .trial)"

# --- what run refuses ----------------------------------------------------------------------------------------------------------------------
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
refused() { # <case> <args>...: exits 2 and runs no reader
  local c=$1; shift
  RUN "$@" >/dev/null 2>&1; check_rc "$c exits 2" 2 "$?"
  check "$c runs no reader" 0 "$(sv_ran)"
}
head -c 100001 /dev/zero | tr '\0' 'x' > "$tmp/big.md"
doc_save=$doc; doc=$tmp/big.md; refused "a document over 100000 bytes"; doc=$tmp/none.md; refused "a missing document"; doc=$doc_save
head -c 100000 /dev/zero | tr '\0' 'x' > "$tmp/edge.md"; doc=$tmp/edge.md
check_rc "a document of exactly 100000 bytes runs" 0 "$(RUN >/dev/null 2>&1; echo $?)"; doc=$doc_save
sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"
RUN >/dev/null
check "an owner's view may repeat a key" 0 "$(RUN >/dev/null 2>&1; echo $?)"
n=$(wc -l < "$table"); rm -rf "$SA_FAKE"/*.runs
refused "an automatic view of a key the table holds" --routed route
check "and writes nothing" "$n" "$(wc -l < "$table")"
check_rc "an unknown brief exits 2" 2 "$(RUN --brief bogus >/dev/null 2>&1; echo $?)"
check_rc "a third instance the quota read lacks exits 2" 2 "$(RUN --third nope >/dev/null 2>&1; echo $?)"
check_rc "--on that is no owner/name#n exits 2" 2 "$(RUN --on acme >/dev/null 2>&1; echo $?)"
check "the take brief reaches the readers" 1 "$(sv_reset; printf '%s\n' "$sv_merge_ok" > "$SA_FAKE/codex.merge"; RUN --brief take >/dev/null; grep -c 'your own approach, its main' "$SA_FAKE/claude.1.prompt")"

finish
