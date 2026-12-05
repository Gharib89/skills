#!/usr/bin/env bash
# scripts/read-lint.sh: the shell standard's read rules and trap rule over
# fixtures, and the wiring that makes them fail the gate. The edit cases run a
# throwaway git repo holding this repo's check.sh and hook config; without prek
# on PATH they do not run.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

fixture=$(mktemp -d); trap 'rm -rf "$fixture"' EXIT
lint() { # <mode> <file>: leaves the exit code in rc and the output in out
  out=$(bash scripts/read-lint.sh "$1" "$2" 2>&1); rc=$?
}
w() { printf '%s\n' "$2" > "$fixture/$1"; }

# --- verdict
w v-bad-if.sh 'x=$(gh api repos/o/r/issues/1)
if jq -e ".state == \"open\"" <<<"$x" >/dev/null; then echo open; fi'
lint verdict "$fixture/v-bad-if.sh"
check_rc "an if jq -e over an unchecked capture fails" 1 "$rc"
case $out in *'v-bad-if.sh:2:'*"capture whose status was never checked"*) check "and names the line and the rule" 0 0 ;; *) check "and names the line and the rule" "line 2 and the rule" "$out" ;; esac

for tool in 'gh api repos/o/r' 'api "$R/issues"' 'nvidia-smi -L' 't3 thread list' 'ffmpeg -i a.mp4' 'gh api repos/o/r && echo got'; do
  w v-bad-bare.sh "raw=\$($tool)
echo \"\$raw\""
  lint verdict "$fixture/v-bad-bare.sh"
  check_rc "a bare capture of '$tool' fails" 1 "$rc"
done
w v-bad-fallback.sh 'a=$(gh api repos/o/r) || a=""
if jq -e ".open" <<<"$a" >/dev/null; then echo open; fi'
lint verdict "$fixture/v-bad-fallback.sh"
check_rc "a || fallback does not validate a later bare jq -e" 1 "$rc"
w v-bad-flags.sh 'a=$(gh api repos/o/r) || a=""
if jq -c -e ".open" <<<"$a" >/dev/null; then echo open; fi'
lint verdict "$fixture/v-bad-flags.sh"
check_rc "jq -c -e is read as jq -e" 1 "$rc"
w v-brace.sh 'a=$(gh api repos/o/r) || { echo unreadable >&2; exit 2; }
if jq -e ".open" <<<"$a" >/dev/null; then echo open; fi'
lint verdict "$fixture/v-brace.sh"
check_rc "a || block that exits is a status check" 0 "$rc"
w v-brace-noexit.sh 'a=$(gh api repos/o/r) || { echo "cannot exit now"; }
if jq -e ".open" <<<"$a" >/dev/null; then echo open; fi'
lint verdict "$fixture/v-brace-noexit.sh"
check_rc "a || block that only mentions exit is no status check" 1 "$rc"
w v-true.sh 'a=$(gh api repos/o/r) || true
if jq -e ".open" <<<"$a" >/dev/null; then echo open; fi'
lint verdict "$fixture/v-true.sh"
check_rc "|| true is a fallback, so a later bare jq -e still fails" 1 "$rc"
w v-decoy.sh 'a=$(gh api repos/o/r) || a=""
[ -n "$a" ] || exit 2
b=$(gh api repos/o/r); if [ $? -ne 0 ]; then exit 2; fi
c=$(gh api repos/o/r)
if [ $? -ne 0 ]; then exit 2; fi
d=$(jq -r ".a || .b" <<<"$a")
printf "%s\n" "$a" "$b" "$c" "$d"'
lint verdict "$fixture/v-decoy.sh"
check_rc "|| and ? inside a filter, an if on \$?, and an -n test are no violation" 0 "$rc"

w v-ok.sh 'x=$(gh api repos/o/r) || exit 2
if jq -e ".a" <<<"$x" >/dev/null; then echo a; fi
y=$(gh api repos/o/r/pulls \
  -f state=all) \
  || y=""
raw=$(gh api -i "$@" 2>/dev/null); rc=$?
mem=$(nvidia-smi -L)
[ -n "$mem" ] || exit 2
z=$(t3 thread list)
[ "$?" -eq 0 ] || exit 2
w=$(jq -r .a <<<"$x")
q=$(gh api repos/o/r)
if ! jq -e ".a" <<<"$q" >/dev/null; then exit 2; fi
if jq -e ".b" <<<"$q" >/dev/null; then echo b; fi
m=$(gh api -X GET repos/o/r) # read-checked: a missing repo is the answer here
# read-checked: a failed list is the answer here
n=$(gh api repos/o/r/labels)
l=$(jq -c ".a" \
  <<<"$x" \
) || exit 2'
lint verdict "$fixture/v-ok.sh"
check_rc "checked, validated and marked reads pass" 0 "$rc"
check "with no output" "" "$out"

w v-noreason.sh 'a=$(gh api repos/o/r) # read-checked:'
lint verdict "$fixture/v-noreason.sh"
check_rc "a marker with no reason does not exempt" 1 "$rc"

# --- paging
w p-bad.sh 'api "$R/issues?state=open&per_page=100" --jq ".[]"'
lint paging "$fixture/p-bad.sh"
check_rc "a per_page list read with no paging fails" 1 "$rc"
case $out in *'p-bad.sh:1:'*"--paginate"*) check "and names the line and the rule" 0 0 ;; *) check "and names the line and the rule" "line 1 and the rule" "$out" ;; esac

w p-ok.sh 'gh api --paginate "repos/o/r/issues?per_page=100"
x=$(gh api "repos/o/r/issues/1/comments?per_page=100") || x=""
if ! jq -e "type == \"array\" and length < 100" <<<"$x" >/dev/null; then exit 2; fi
# paged: per_page=1 sorted newest first, one item wanted
gh api "repos/o/r/pulls?sort=created&direction=desc&per_page=1" \
  --jq first
gh api repos/o/r/pulls -f per_page=5 # paged: newest five wanted
while :; do
  y=$(gh api "repos/o/r/pulls?per_page=100&page=$p")
  more=$(jq "length == 100" <<<"$y")
done'
lint paging "$fixture/p-ok.sh"
check_rc "paginated, full-page-refusing and marked reads pass" 0 "$rc"
check "with no output" "" "$out"

w p-bad-size.sh 'gh api "repos/o/r/issues?per_page=50" --jq ".[]"
x=1; if [ "${#y}" -lt 3 ]; then echo "$x" | jq "length < 100"; fi'
lint paging "$fixture/p-bad-size.sh"
check_rc "a full-page test for another size does not clear the read" 1 "$rc"
w p-decoy.sh 'gh api "repos/o/r/issues?per_page=100" --jq "if length == 100 then error(\"full\") else . end"
# per_page=100 in a comment is no read'
lint paging "$fixture/p-decoy.sh"
check_rc "a refusal inside the statement clears it, and a comment is no read" 0 "$rc"

w p-noreason.sh 'gh api "repos/o/r/issues?per_page=20" # paged:'
lint paging "$fixture/p-noreason.sh"
check_rc "a marker with no reason does not exempt" 1 "$rc"

# --- mktemp: each temp file a trap in scope names (incidents #1441, #1468, #1498)
w m-second.sh 'log=$(mktemp); trap '"'"'rm -f "$log"'"'"' EXIT
out=$(mktemp)
gh api repos/o/r > "$out" 2> "$log"'
lint mktemp "$fixture/m-second.sh"
check_rc "a second mktemp beside a trap for another file fails" 1 "$rc"
case $out in *'m-second.sh:2:'*'$out'*) check "and names the line and the variable" 0 0 ;; *) check "and names the line and the variable" 'line 2 and $out' "$out" ;; esac
w m-func.sh 'review() {
  local stderr
  stderr=$(mktemp) || return 2
  claude -p hi 2> "$stderr"
}'
lint mktemp "$fixture/m-func.sh"
check_rc "a mktemp in a function with no trap fails" 1 "$rc"
w m-func-other.sh 'call() {
  local f h
  f=$(mktemp); trap '"'"'rm -f "$f"; trap - RETURN'"'"' RETURN
  h=$(mktemp)
  az --debug rest --body "@$f" 2> "$h"
}'
lint mktemp "$fixture/m-func-other.sh"
check_rc "a temp file beside a RETURN trap for another variable fails" 1 "$rc"
case $out in *'m-func-other.sh:4:'*) check "and names line 4" 0 0 ;; *) check "and names line 4" 'line 4' "$out" ;; esac
case $out in *'m-func-other.sh:3:'*) check "and not the trapped line 3" 'no line 3' "$out" ;; *) check "and not the trapped line 3" 0 0 ;; esac
w m-other-scope.sh 'a() { f=$(mktemp); trap '"'"'rm -f "$f"; trap - RETURN'"'"' RETURN; }
b() {
  f=$(mktemp)
  echo "$f"
}'
lint mktemp "$fixture/m-other-scope.sh"
check_rc "a RETURN trap in another function does not clear it" 1 "$rc"
w m-local.sh 'trap '"'"'rm -f "$f"'"'"' EXIT
g() {
  local f
  f=$(mktemp)
}'
lint mktemp "$fixture/m-local.sh"
check_rc "a top-level trap does not clear a name the function declared local" 1 "$rc"
w m-local-exit.sh 'g() {
  local t
  t=$(mktemp)
  trap '"'"'rm -f "$t"'"'"' EXIT
}'
lint mktemp "$fixture/m-local-exit.sh"
check_rc "an EXIT trap in the function does not clear a local" 1 "$rc"
w m-nextline.sh 'trap '"'"'rm -f "$f"'"'"' EXIT
g()
{
  local f; f=$(mktemp)
}'
lint mktemp "$fixture/m-nextline.sh"
check_rc "a function whose brace opens on the next line is still a scope" 1 "$rc"
w m-gnu.sh 'g()
  {
    trap '"'"'rm -f "$h"; trap - RETURN'"'"' RETURN
  }
h=$(mktemp)'
lint mktemp "$fixture/m-gnu.sh"
check_rc "an indented next-line brace closes its function, so its RETURN trap does not reach a later top-level file" 1 "$rc"
w m-declare.sh 'trap '"'"'rm -f "$f" "$g" "$k"'"'"' EXIT
a() { declare -g f; f=$(mktemp); }
b() {
  typeset g
  g=$(mktemp)
}
c() {
  local msg="two words" k
  k=$(mktemp)
}'
lint mktemp "$fixture/m-declare.sh"
case $out in *'m-declare.sh:5:'*'m-declare.sh:9:'*) check "typeset and a local after a spaced value are local" 1 "$rc" ;; *) check "typeset and a local after a spaced value are local" 'lines 5 and 9' "$out" ;; esac
case $out in *'m-declare.sh:2:'*) check "and declare -g is not flagged" 'no line 2' "$out" ;; *) check "and declare -g is not flagged" 0 0 ;; esac
w m-esc.sh 'f=$(mktemp)
trap "echo \\" EXIT; trap '"'"'rm -f "$f"'"'"' EXIT'
lint mktemp "$fixture/m-esc.sh"
check_rc "an escaped backslash before a closing quote ends the action there" 0 "$rc"
for form in 'f=`mktemp`' 'f=$(TMPDIR=/x mktemp)' 'f=$(env TMPDIR=/x mktemp)'; do
  w m-form.sh "$form"
  lint mktemp "$fixture/m-form.sh"
  check_rc "an untrapped $form fails" 1 "$rc"
done
w m-toplevel-return.sh 'f=$(mktemp); trap '"'"'rm -f "$f"'"'"' RETURN'
lint mktemp "$fixture/m-toplevel-return.sh"
check_rc "a top-level RETURN trap is no exit cleanup" 1 "$rc"
w m-commented.sh 'f=$(mktemp) # trap '"'"'rm -f "$f"'"'"' EXIT'
lint mktemp "$fixture/m-commented.sh"
check_rc "a trap in a trailing comment is no trap" 1 "$rc"
w m-noreason.sh 'f=$(mktemp) # mktemp-checked:'
lint mktemp "$fixture/m-noreason.sh"
check_rc "a marker with no reason does not exempt" 1 "$rc"

# The flagged line numbers in $out, space-separated.
flagged() { printf '%s\n' "$out" | sed -n 's/^[^:]*:\([0-9]*\):.*/\1/p' | tr '\n' ' ' | sed 's/ $//'; }
w m-replaced-exit.sh 'a=$(mktemp); trap '"'"'rm -f "$a"'"'"' EXIT
b=$(mktemp); trap '"'"'rm -f "$b"'"'"' EXIT'
lint mktemp "$fixture/m-replaced-exit.sh"
check "a top-level EXIT trap a later one replaced does not clear its file, the last one does" "1" "$(flagged)"
w m-replaced-return.sh 'f() {
  local x y
  x=$(mktemp); trap '"'"'rm -f "$x"; trap - RETURN'"'"' RETURN
  y=$(mktemp); trap '"'"'rm -f "$y"; trap - RETURN'"'"' RETURN
}'
lint mktemp "$fixture/m-replaced-return.sh"
check "a RETURN trap a later one in the function replaced does not clear its file, the last one does" "3" "$(flagged)"
w m-replaced-fn.sh 'a=$(mktemp); trap '"'"'rm -f "$a"'"'"' EXIT
g() { b=$(mktemp); trap '"'"'rm -f "$b"'"'"' EXIT; }'
lint mktemp "$fixture/m-replaced-fn.sh"
check "an EXIT trap set in a function replaces the top-level one and clears its own file" "1" "$(flagged)"
w m-print.sh 'a=$(mktemp); trap '"'"'rm -f "$a"'"'"' EXIT
trap -p EXIT; trap -l'
lint mktemp "$fixture/m-print.sh"
check_rc "trap -p and trap -l replace no trap" 0 "$rc"

ok() { lint mktemp "$fixture/$1.sh"; check_rc "$1: $2 passes" 0 "$rc"; check "$1: with no output" "" "$out"; }
w m-ok.sh 'tmp=$(mktemp -d) || exit 2
log=$(mktemp) err=$(mktemp)
one() { local f; f=$(mktemp); trap '"'"'rm -f "$f"; trap - RETURN'"'"' RETURN; echo "$f"; }
two() {
  local e out
  e=$(mktemp) || return 2
  out=$(mktemp)
  trap '"'"'rm -f "$e" "$out"; trap - RETURN'"'"' RETURN
}
glob() {
  g=$(mktemp)
}
callee() {
  # mktemp-checked: an explicit rm -f below, under two'"'"'s RETURN trap
  local h; h=$(mktemp)
  x=$(mktemp) # mktemp-checked: removed on the single exit path below
  rm -f "$h" "$x"
}
# mktemp in a comment is no temp file
trap '"'"'rm -rf "$tmp"; rm -f "$log" "$err" "$g"'"'"' EXIT'
ok m-ok "one combined EXIT trap, RETURN traps, a global and marked callees"
w m-ok-cont.sh 'f() {
  local e
  e=$(mktemp) || return 2
  trap '"'"'rm -f "${e}"; trap - RETURN'"'"' \
    RETURN
}'
ok m-ok-cont "a braced name and a signal on a continued line"
w m-ok-fn.sh 'cleanup() { rm -f "$buf"; }
trap cleanup EXIT INT
buf=$(command mktemp)'
ok m-ok-fn "a cleanup function named by the trap"
w m-ok-qfn.sh 'qclean() { rm -f "$qb"; }
trap '"'"'qclean'"'"' EXIT
qb=$(mktemp)'
ok m-ok-qfn "a quoted cleanup function"
w m-ok-dq.sh 'dq=$(mktemp); trap "rm -f \"$dq\"" EXIT'
ok m-ok-dq "a double-quoted action"
w m-ok-dd.sh 'dd=$(mktemp); trap -- '"'"'rm -f "$dd"'"'"' EXIT'
ok m-ok-dd "trap --"
w m-ok-zero.sh 'zero=$(mktemp); trap '"'"'rm -f "$zero"'"'"' 0'
ok m-ok-zero "signal 0"

check_rc "a missing file is a tooling error" 2 "$(bash scripts/read-lint.sh paging "$fixture/none.sh" >/dev/null 2>&1; echo $?)"

# --- wiring
check "full runs the verdict lint as its own row" 1 \
  "$(grep -c '^read-verdict|scripts/read-lint.sh verdict$' scripts/check.sh)"
check "full runs the paging lint as its own row" 1 \
  "$(grep -c '^list-paging|scripts/read-lint.sh paging$' scripts/check.sh)"
check "the repo's own scripts pass the verdict lint" "0" "$(bash scripts/read-lint.sh verdict >/dev/null 2>&1; echo $?)"
check "the repo's own scripts pass the paging lint" "0" "$(bash scripts/read-lint.sh paging >/dev/null 2>&1; echo $?)"
check "full runs the mktemp lint as its own row" 1 \
  "$(grep -c '^mktemp-trap|scripts/read-lint.sh mktemp$' scripts/check.sh)"
check "the repo's own skills pass the mktemp lint" "0" "$(bash scripts/read-lint.sh mktemp >/dev/null 2>&1; echo $?)"

if ! command -v prek >/dev/null; then
  skipped "read lints at the edit rung: prek is not on PATH"
  finish
fi
r=$fixture/repo
mkdir -p "$r/scripts" "$r/skills/demo/scripts"
cp scripts/check.sh scripts/read-lint.sh scripts/token-limit-check.sh "$r/scripts/"
cp .pre-commit-config.yaml "$r/"
git -C "$r" init -q
edit() { out=$(cd "$r" && CLAUDE_CODE_REMOTE='' bash scripts/check.sh edit "$1" 2>&1); rc=$?; }

cp "$fixture/v-bad-if.sh" "$r/skills/demo/scripts/bad.sh"
edit skills/demo/scripts/bad.sh
check_rc "an edited script with an unchecked jq -e capture fails the edit rung" 1 "$rc"
cp "$fixture/p-bad.sh" "$r/skills/demo/scripts/bad.sh"
edit skills/demo/scripts/bad.sh
check_rc "an edited script with an unpaged list read fails the edit rung" 1 "$rc"
cp "$fixture/m-second.sh" "$r/skills/demo/scripts/bad.sh"
edit skills/demo/scripts/bad.sh
check_rc "an edited script with an untrapped mktemp fails the edit rung" 1 "$rc"
printf '#!/usr/bin/env bash\nx=$(gh api repos/o/r) || exit 2\nprintf "%%s\\n" "$x"\n' > "$r/skills/demo/scripts/good.sh"
edit skills/demo/scripts/good.sh
check_rc "a conforming script passes" 0 "$rc"
case $out in *'"verdict":"pass"'*) check "and the rung read it" 0 0 ;; *) check "and the rung read it" 'verdict pass' "$out" ;; esac

finish
