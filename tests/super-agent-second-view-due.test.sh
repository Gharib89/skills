#!/usr/bin/env bash
# super-agent's `second-view due`, `take` and `trial` (#1393), driven through their command lines
# over fake `gh` (tests/super-agent-fake.sh): `due` lists the settled design tasks whose Result
# links a spec or an ADR and that have no second view yet, once per document, when the codex
# reader's quota passes (ahead of pace, over its floors); `take` and `trial` keep the trial table.
# The run itself: tests/super-agent-second-view.test.sh.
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

# entries <json object of ledger entries>: the ledger holds exactly these
entries() { mkdir -p "$state"; jq -n --argjson e "$1" '{entries: $e, rulings: []}' > "$led"; }
# task <slug> <job> <result> [<branch>] [<headless>]: one settled task entry
task() {
  jq -cn --arg k "task:$1" --arg j "$2" --arg r "$3" --arg b "${4:-}" --argjson h "${5:-false}" \
    '{($k): {key: $k, kind: "task", stage: "settled", job: $j, result: $r, branch: $b, settled_at: "2026-11-28T00:00:00Z", headless: $h}}'
}
D() { SV due --ledger "$led" --fleet "$tmp/fleet.json" --quota "$tmp/q.json"; }
adr='the cache ADR is drafted https://github.com/acme/widgets/blob/task/x/docs/adr/0009-x.md'
pulls=$SA_FAKE/gh/repos_acme_widgets_pulls_head_acme_3Atask_2Fx_state_all

# --- the contract every script keeps ------------------------------------------------------
out=$(SV --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage line" "usage: second-view" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
check "--help writes nothing on stderr" "" "$(cat "$tmp/err")"
check_rc "a bare call exits 2" 2 "$(SV >/dev/null 2>&1; echo $?)"
check_rc "an unknown subcommand exits 2" 2 "$(SV bogus --ledger "$led" >/dev/null 2>&1; echo $?)"
check_rc "due with no --quota exits 2" 2 "$(SV due --ledger "$led" --fleet "$tmp/fleet.json" >/dev/null 2>&1; echo $?)"

# --- due: a settled design task whose Result links a spec or an ADR ----------------------------
sv_reset
entries "$(task adr-x design "$adr" task/x)"
echo '[{"number":7}]' > "$pulls"
out=$(D); rc=$?
check_rc "due exits 0" 0 "$rc"
check "a design task linking an ADR blob is due, keyed by repo and path with the branch stripped" "acme/widgets:docs/adr/0009-x.md" "$(jq -r '.due[0].key' <<<"$out")"
check "its PR is the open or closed one whose head is the branch" "acme/widgets#7" "$(jq -r '.due[0].on' <<<"$out")"
check "its row names the task, the link and a label" "task:adr-x $(jq -r '.due[0].link' <<<"$out" | grep -c '/docs/adr/0009-x.md') the cache ADR is drafted" \
  "$(jq -r '.due[0] | "\(.task) 1 \(.label)"' <<<"$out")"
check "and nothing is skipped" '[]' "$(jq -c .skipped <<<"$out")"
printf '%s\n' '{"at":"2026-11-28T00:00:00Z","event":"view","view":1,"key":"acme/widgets:docs/adr/0009-x.md","trial":true}' > "$table"
check "a second due, after a view of that key, lists nothing" '{"due":[],"skipped":[]}' "$(D | jq -c .)"
rm -f "$table"
entries "$(task a-1 design "see the spec https://github.com/acme/widgets/issues/12")"
out=$(D)
check "a github issue link is keyed owner/name#n, and its own PR" "acme/widgets#12 acme/widgets#12" "$(jq -r '.due[0] | "\(.key) \(.on)"' <<<"$out")"
entries "$(task a-2 design "wrote the SPEC /home/ribo/notes/spec-x.md")"
check "a local path is its own key, with no PR; the word spec is case-insensitive" "/home/ribo/notes/spec-x.md null" "$(D | jq -r '.due[0] | "\(.key) \(.on)"')"
entries "$(task a-3 research "the ADR is in https://github.com/acme/widgets/issues/12")"
check "a non-design task is not due" '[]' "$(D | jq -c .due)"
entries "$(task a-3b code "the spec https://github.com/acme/widgets/issues/12")"
check "a ship (code) task is not due" '[]' "$(D | jq -c .due)"
entries "$(task a-4 design "the ADR https://github.com/acme/widgets/issues/12" "" true)"
check "a headless entry is not due" '[]' "$(D | jq -c .due)"
entries "$(task a-5 design "a plan for the cache https://github.com/acme/widgets/issues/12")"
check "a Result naming no spec or ADR is not due" '[]' "$(D | jq -c .due)"
echo '[]' > "$SA_FAKE/gh/repos_acme_widgets_pulls_head_acme_3Amain_state_all"
entries "$(task a-6 design "a plan https://github.com/acme/widgets/blob/main/docs/adr/0001-y.md")"
check "a /adr/ path in the link is enough, and with no branch the first segment is stripped" "acme/widgets:docs/adr/0001-y.md" "$(D | jq -r '.due[0].key')"

# --- due: the reader quota test, once per document --------------------------------------------
entries "$(task adr-x design "$adr" task/x)"
sv_quota 0.9 0.2
out=$(D)
check "with codex behind pace the document is skipped, not due" "[] behind pace" "$(jq -r '"\(.due) \(.skipped[0].reason)"' <<<"$out" | sed 's/\[\]/[]/')"
check "a skipped line is written" "skipped acme/widgets:docs/adr/0009-x.md task:adr-x behind pace" "$(jq -r '"\(.event) \(.key) \(.task) \(.reason)"' "$table")"
sv_quota 0.9 0.9
check "a later due, ahead of pace again, lists it nowhere" '{"due":[],"skipped":[]}' "$(D | jq -c .)"
rm -f "$table"
sv_quota 0.9 0.9 0.05
out=$(D)
check "under the five-hour floor it is skipped" "5 hour bucket under the 5 hour floor 0.1" "$(jq -r '.skipped[0].reason' <<<"$out")"
check "and a later due lists it nowhere" '{"due":[],"skipped":[]}' "$(sv_quota 0.9 0.9; D | jq -c .)"
rm -f "$table"
quotas "$(inst claude claude 0.9 ok)"
check "with no codex instance it is skipped with that reason" "no codex instance" "$(D | jq -r '.skipped[0].reason')"
rm -f "$table"
good=$(bk "$(wk week 0.9 0.5)"); low=$(bk "$(wk week 0.2 0.5)")
# the fleet holds codex-b too: route skips a quota-read instance the fleet's providers lack (#1575)
jq '.providers["codex-b"] = {driver: "codex"}' "$tmp/fleet.json" > "$tmp/fleet.new" && mv "$tmp/fleet.new" "$tmp/fleet.json"
quotas "$(inst claude claude 0.9 ok "$good")" "$(inst codex codex 0.2 ok "$low")" "$(inst codex-b codex 0.9 ok "$good")"
out=$(D)
check "a second codex instance that passes makes the document due though the first is behind pace" "acme/widgets:docs/adr/0009-x.md []" "$(jq -r '"\(.due[0].key) \(.skipped)"' <<<"$out" | sed 's/\[\]/[]/')"
quotas "$(inst claude claude 0.9 ok "$good")" "$(inst codex codex 0.2 ok "$low")" "$(inst codex-b codex 0.9 ok "$good" | jq -c '.["codex-b"].auth = "failed"')"
check "a codex instance whose auth failed does not count: with the other behind pace the document is skipped" "behind pace" "$(D | jq -r '.skipped[0].reason')"
rm -f "$table"
sv_quota 0.9 0.9
jq '.providers.codex.route = false' "$tmp/fleet.json" > "$tmp/fleet.new" && mv "$tmp/fleet.new" "$tmp/fleet.json"
check "a codex reader the owner set route false is never picked: the document is skipped with that reason" "[] route false" "$(D | jq -r '"\(.due) \(.skipped[0].reason)"')"
sv_fleet
rm -f "$table"
quotas "$(inst claude claude 0.9 ok "$(bk "$(wk week 0.9 0.5)" "$(wk week-opus 0.02 0.5)")")" "$(inst codex codex 0.9 ok "$good")"
out=$(D)
check "a claude reader whose week has headroom but whose design model's family bucket is under the reserve is not picked" "[] no claude reader" "$(jq -r '"\(.due) \(.skipped[0].reason)"' <<<"$out" | sed 's/\[\]/[]/')"
rm -f "$table"
sv_quota 0.02 0.9
out=$(D)
check "a claude reader under its weekly floor skips the document" "[] no claude reader" "$(jq -r '"\(.due) \(.skipped[0].reason)"' <<<"$out" | sed 's/\[\]/[]/')"
check "and the skip is written, so the document is not listed again" "skipped acme/widgets:docs/adr/0009-x.md no claude reader" "$(jq -r '"\(.event) \(.key) \(.reason)"' "$table")"
sv_quota 0.9 0.9

# --- take and trial: the trial table's view lines, hand-written ----------------------------------
view() { # <n> <trial> <at>: a view line with B3 only_B, A1/B1 shared, A2 only_A, A3/B2 disagree
  jq -cn --argjson n "$1" --argjson t "$2" --arg at "$3" '{at: $at, event: "view", view: $n, key: "acme/widgets#\($n)", label: "x", trial: $t, one_view: null, where: "w",
    readers: {A: {vendor: "Claude"}, B: {vendor: "Codex"}}, points: {shared: 1, only_A: 1, only_B: 1, disagree: 1},
    ids: {A1: "shared", B1: "shared", A2: "only_A", B3: "only_B", A3: "disagree", B2: "disagree"}, spent: {claude: 12, codex: null}}'
}
rm -f "$table"; view 1 true 2026-11-20T00:00:00Z > "$table"
out=$(SV take B3 --ledger "$led"); rc=$?
check_rc "take exits 0" 0 "$rc"
check "take answers what it recorded" '{"recorded":true,"view":1,"point":"B3","section":"only_B"}' "$(jq -c . <<<"$out")"
check "the table holds a taken line with the point's section" '{"event":"taken","view":1,"point":"B3","section":"only_B"}' "$(tail -1 "$table" | jq -c '{event, view, point, section}')"
check "taking the same point again records nothing and says so" '{"recorded":false,"reason":"already taken"}' "$(SV take B3 --ledger "$led" | jq -c .)"
check "and the table still holds one taken line for it" 1 "$(jq -c 'select(.event == "taken" and .point == "B3")' "$table" | wc -l)"
SV take A1 --ledger "$led" >/dev/null; SV take A3 --ledger "$led" >/dev/null
out=$(SV trial --ledger "$led")
check "trial holds the view's points per section" '{"shared":1,"only_A":1,"only_B":1,"disagree":1}' "$(jq -c '.views[0].points' <<<"$out")"
check "taken per section" '{"disagree":1,"only_B":1,"shared":1}' "$(jq -cS '.views[0].taken' <<<"$out")"
check "and spent per instance" '{"claude":12,"codex":null}' "$(jq -c '.views[0].spent' <<<"$out")"
check "the trial has not ended with one view a week old" false "$(jq -c .ended <<<"$out")"
out=$(SV take B9 --ledger "$led" 2>/dev/null); rc=$?
check_rc "a point the view lacks exits 1" 1 "$rc"
check "and is named" "B9 is not a point of view 1" "$(jq -r .error <<<"$out")"
check "and writes no line" 0 "$(grep -c '"B9"' "$table")"
view 2 false 2026-11-21T00:00:00Z >> "$table"
out=$(SV take B3 --ledger "$led"); before=$(wc -l < "$table")
check "take defaults to the latest view; one outside the trial records nothing" '{"recorded":false,"reason":"not in the trial"}' "$(jq -c . <<<"$out")"
check "no line was written for it" "$before" "$(wc -l < "$table")"
check "trial lists trial views only" "[1]" "$(SV trial --ledger "$led" | jq -c '[.views[].view]')"
check "take --view 1 reaches the earlier view" '{"recorded":true,"view":1,"point":"A2","section":"only_A"}' "$(SV take A2 --ledger "$led" --view 1 | jq -c .)"
check_rc "take on a ledger with no views exits 1" 1 "$(SV take A1 --ledger "$tmp/none/ledger.json" >/dev/null 2>&1; echo $?)"
rm -f "$table"; for n in 1 2 3 4 5 6 7 8; do view "$n" true "2026-11-2${n}T00:00:00Z" >> "$table"; done
check "the trial ends with 8 trial views" true "$(SV trial --ledger "$led" | jq .ended)"
rm -f "$table"; view 1 true 2026-10-10T00:00:00Z > "$table"
check "a first view 27 days old has not ended it" false "$(SV trial --ledger "$led" | jq .ended)"
edge() { sv_ago "$1"; }
rm -f "$table"; view 1 true "$(edge 3628800)" > "$table"
check "a first view exactly 6 weeks old has ended it" true "$(SV trial --ledger "$led" | jq .ended)"
rm -f "$table"; view 1 true "$(edge 3628799)" > "$table"
check "and one a second short of 6 weeks has not" false "$(SV trial --ledger "$led" | jq .ended)"
printf 'not json\n' > "$table"
check_rc "a table that is no JSON lines exits 2" 2 "$(SV trial --ledger "$led" >/dev/null 2>&1; echo $?)"

finish
