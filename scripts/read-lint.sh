#!/usr/bin/env bash
# The two read rules and the trap rule of docs/contributing/standards/shell.md,
# linted. Each recurred in merged PRs because nothing looked: a failed read
# taken as an answer (#1088, #1089, #1092, #1135, #1160, #1171), a list read
# that stops at its first page (#1108, #1161), and a temp file no trap removes
# (#1441, #1468, #1498). `scripts/check.sh full` runs each mode as its own row,
# and the edit rung runs each on an edited script through the
# `read-verdict-lint`, `list-paging-lint` and `mktemp-trap-lint` pre-commit
# hooks.
#
#   scripts/read-lint.sh verdict [<script>...]   a failed read taken as a verdict
#   scripts/read-lint.sh paging  [<script>...]   an unpaged list read
#   scripts/read-lint.sh mktemp  [<script>...]   a temp file no trap removes
#   default files: every *.sh under skills/*/scripts (mktemp: under skills/)
#
# verdict. A statement is one line, or the lines a trailing backslash joins.
#  - A capture `v=$(gh|api|t3|ffmpeg|nvidia-smi ...)` fails with no `||` that
#    ends in exit, return, continue, break, fail, tooling, die, refuse or
#    unavailable (alone or in a one-line `{ ...; }` block), not under `if`/`!`/`while`, and no
#    `$?`, `[ -n "$v" ]` or `! jq -e` read of it after. `api` is ship's wrapper
#    over `gh api`. `|| v=''` or `|| true` is a deliberate answer, no bare capture, but a
#    later bare `jq -e` over `v` still fails. `jq` is not in that list: a `jq -r` over data the script already holds is not a
#    read of the outside (255 such sites); the `jq -e` form below covers it.
#  - A bare `if jq -e ... <<<"$v"` (not negated) fails when `v` was last
#    captured by `$(...)` with none of those checks and no earlier
#    `! jq -e ... <<<"$v"` validating it: jq's exit 2 or 5 on an empty or
#    broken capture takes the same branch as "no", a silent verdict.
#  Exempt: a statement carrying `# read-checked: <reason>` (the reason is
#  required), on one of its lines or the comment line directly above it, for a
#  read whose failure is the answer on purpose.
#
# paging. A statement with `per_page=` fails unless it carries `--paginate`, or
# the next 8 lines test a full page (`length < 100`, `length == 100`), or it
# carries `# paged: <reason>` (the reason is required), for a read that needs
# only the newest items and so sorts and bounds its page, or follows its own
# paging. The marker sits on a line of the statement or on the comment line
# directly above it, since a trailing backslash leaves no room for one.
#
# mktemp. A `v=$(mktemp ...)` (or backticks, or an `env`, `command` or
# `NAME=value` prefix) fails unless a trap in its scope names `$v`: a RETURN
# trap in the same function, or an EXIT (or 0) trap at top level or in the same
# function, which covers a global but not a name the function declared
# `local`, `typeset` or `declare` without `-g` (gone when the EXIT trap fires).
# Only the last trap set on a signal counts, since a later one replaces it:
# EXIT across the file, RETURN within the function. A trap whose action is one
# word names `$v` when the function of that name does. A function is its
# definition line, or the next when its brace opens there, up to the line
# holding its closing brace at that brace line's indent, or that one line when
# it closes there. Grepping a file for any `trap` misses a second temp file
# beside a trapped one, two of the three incidents (#1468, #1498). Exempt: a
# statement carrying `# mktemp-checked: <reason>` the same way, for a callee
# that takes an explicit `rm -f` under its caller's RETURN trap, a file a
# sourcing script's trap removes, or one an `rm -f` removes before a later
# trap replaces its own.
#
# stdout: one `<file>:<line>: ...` line per violation, nothing when clean
# exit: 0 clean · 1 a violation · 2 tooling
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

mode=${1:-}
case $mode in verdict | paging | mktemp) shift ;; *) printf 'usage: read-lint.sh verdict|paging|mktemp [<script>...]\n' >&2; exit 2 ;; esac
if [ "$#" -eq 0 ]; then
  under='skills/*/scripts/*'; [ "$mode" = mktemp ] && under='skills/*'
  while IFS= read -r f; do set -- "$@" "$f"; done < <(find skills -path "$under" -name '*.sh' | LC_ALL=C sort)
fi
for f in "$@"; do [ -f "$f" ] || { printf 'not a file: %s\n' "$f" >&2; exit 2; }; done

rc=0
for f in "$@"; do
  out=$(awk -v mode="$mode" -v q="'" '
    # Names $v: a "$v" or "${v" not followed by more of a name.
    function names(text, v) { return text ~ ("\\$\\{?" v "([^A-Za-z0-9_]|$)") }
    function mktemp_lint(   i, l, d, k, ind, op, cl, o, c, s, t, rest, act, sig, a, v, sc, ok, m, mt, loc, nl, w, nw, j, x, m2) {
      # Scopes: fn[i] is the function raw line i sits in, 0 at top level.
      d = 0; nfn = 0
      for (i = 1; i <= NR; i++) {
        l = raw[i]
        fn[i] = d ? stk[d] : 0
        if (l ~ /^[ \t]*#/) continue
        # A definition whose brace opens alone on the next line: read the two
        # as one, the closing brace expected at the indent of the opening one.
        nl = (l ~ /\(\)[ \t]*$/ && i < NR && raw[i + 1] ~ /^[ \t]*[{(][ \t]*$/)
        if (nl) { i++; ind = raw[i]; sub(/[^ \t].*$/, "", ind); k = raw[i]; sub(/^[ \t]*/, "", k); l = l " " k }
        if (match(l, /^[ \t]*(function[ \t]+[A-Za-z_][A-Za-z0-9_:.-]*[ \t]*(\(\))?|[A-Za-z_][A-Za-z0-9_:.-]*[ \t]*\(\))[ \t]*[{(]/)) {
          nfn++; fn[i] = nfn; if (nl) fn[i - 1] = nfn
          k = l; sub(/^[ \t]*(function[ \t]+)?/, "", k); sub(/[ \t({].*$/, "", k); fname[nfn] = k; body[nfn] = l
          if (!nl) { ind = l; sub(/[^ \t].*$/, "", ind) }
          op = substr(l, RSTART + RLENGTH - 1, 1); cl = (op == "{") ? "}" : ")"
          o = l; gsub("[^" op "]", "", o); c = l; gsub("[^\\" cl "]", "", c)
          if (length(o) > length(c)) { d++; stk[d] = nfn; sind[d] = ind; scl[d] = cl }
          continue
        }
        if (d) {
          body[stk[d]] = body[stk[d]] "\n" l
          if (substr(l, 1, length(sind[d]) + 1) == sind[d] scl[d]) d--
        }
      }
      # Traps: each one, its scope, its signals and what its action reads.
      ntr = 0
      for (s = 1; s <= n; s++) {
        t = st[s]; sub(/[ \t]#.*$/, "", t)
        while (match(t, /(^|[ \t;&|({])trap[ \t]+(--[ \t]+)?/)) {
          t = substr(t, RSTART + RLENGTH)
          if (substr(t, 1, 1) == q) { act = substr(t, 2); sub(q ".*$", "", act); rest = substr(t, length(act) + 3) }
          else if (t ~ /^"/) {
            # Up to the first quote no backslash escapes; a backslash takes the next character.
            for (k = 2; k <= length(t) && substr(t, k, 1) != "\""; k++) if (substr(t, k, 1) == "\\") k++
            act = substr(t, 2, k - 2); rest = substr(t, k + 1)
          }
          else { act = t; sub(/[ \t;].*$/, "", act); rest = substr(t, length(act) + 1) }
          # `trap -p` and `trap -l` print; they set no trap.
          if (act ~ /^-[pl]$/) { t = rest; continue }
          for (k = 1; k <= nfn; k++) if (fname[k] == act) act = act "\n" body[k]
          sig = rest; sub(/[;&|].*$/, "", sig)
          # Signals as " W1 W2 ", signal 0 read as EXIT.
          nw = split(sig, w, /[ \t]+/); sig = " "
          for (j = 1; j <= nw; j++) if (w[j] != "") sig = sig (w[j] == "0" ? "EXIT" : w[j]) " "
          ntr++; tsc[ntr] = fn[ln[s]]; tsig[ntr] = sig; tact[ntr] = act
          t = rest
        }
      }
      # A later trap on a signal replaces an earlier one: EXIT anywhere in the
      # file, RETURN in the same function. Only the last keeps that signal.
      for (m = 1; m <= ntr; m++) {
        nw = split(tsig[m], w, " "); live[m] = " "
        for (j = 1; j <= nw; j++) {
          x = w[j]
          for (m2 = m + 1; m2 <= ntr; m2++) if (index(tsig[m2], " " x " ") && (x == "EXIT" || tsc[m2] == tsc[m])) break
          if (m2 > ntr) live[m] = live[m] x " "
        }
      }
      for (s = 1; s <= n; s++) {
        t = st[s]; sub(/[ \t]#.*$/, "", t)
        mt = st[s] " " ab[s]
        if (mt ~ /#[ \t]*mktemp-checked:[ \t]*[^ \t]/) continue
        sc = fn[ln[s]]
        while (match(t, /(^|[ \t;&|(])[A-Za-z_][A-Za-z0-9_]*="?(\$\(|`)[ \t]*((command|env)[ \t]+)?([A-Za-z_][A-Za-z0-9_]*=[^ \t]*[ \t]+)*mktemp([ \t)`]|$)/)) {
          a = substr(t, RSTART, RLENGTH); t = substr(t, RSTART + RLENGTH)
          v = a; sub(/^[ \t;&|(]/, "", v); sub(/=.*$/, "", v)
          # A top-level trap cannot reach a name the function declared local.
          # `declare -g` declares a global, so a flag holding g is no local.
          loc = sc && body[sc] ~ ("(^|[\n;&|( \t])(local|declare|typeset)[ \t]+([^\n;&|]*[ \t])?" v "([ \t=;]|$|\n)") \
            && body[sc] !~ ("(^|[\n;&|( \t])declare[ \t]+(-[A-Za-z]+[ \t]+)*-[A-Za-z]*g[A-Za-z]*[ \t]+([^\n;&|]*[ \t])?" v "([ \t=;]|$|\n)")
          ok = 0
          for (m = 1; m <= ntr; m++)
            if (names(tact[m], v) && ((sc && tsc[m] == sc && index(live[m], " RETURN ")) || ((tsc[m] == 0 || tsc[m] == sc) && !loc && index(live[m], " EXIT ")))) ok = 1
          if (!ok) printf "%s:%d: $%s holds a mktemp file no trap in its scope names; add an EXIT trap at top level or a RETURN trap in its function, or mark a callee under its caller" q "s RETURN trap with a `# mktemp-checked: <reason>` marker\n", FILENAME, ln[s], v
        }
      }
    }
    # Statements first: a trailing backslash joins the next line.
    { raw[NR] = $0 }
    END {
      n = 0; cur = ""; start = 0
      for (i = 1; i <= NR; i++) {
        l = raw[i]
        if (l ~ /^[ \t]*#/ && cur == "") { lastc = i; lastcl = l; continue }
        if (cur == "") { start = i; above = (lastc == i - 1) ? lastcl : "" }
        joined = (l ~ /\\[ \t]*$/)
        sub(/\\[ \t]*$/, "", l)
        cur = cur " " l
        # An assignment capture runs on while its `$(` is open, so its `|| ...` is read.
        if (!joined && cur ~ /=\$\(/) {
          o = cur; gsub(/[^(]/, "", o); c = cur; gsub(/[^)]/, "", c)
          if (length(o) > length(c) && i < NR) joined = 1
        }
        if (!joined) { n++; st[n] = cur; ab[n] = above; ln[n] = start; endl[n] = i; cur = "" }
      }
      if (mode == "mktemp") { mktemp_lint(); exit }
      for (s = 1; s <= n; s++) {
        t = st[s]
        mt = t " " ab[s]
        marked = (mt ~ /#[ \t]*read-checked:[ \t]*[^ \t]/)
        if (mode == "paging") {
          if (t !~ /per_page=/ || t ~ /--paginate/ || mt ~ /#[ \t]*paged:[ \t]*[^ \t]/) continue
          ok = 0
          pp = t; sub(/^.*per_page=/, "", pp); sub(/[^0-9].*$/, "", pp)
          rx = "length\\)?[ \t]*(==|<|>=)[ \t]*" pp "([^0-9]|$)"
          if (pp != "" && t ~ rx) ok = 1
          for (i = endl[s] + 1; i <= endl[s] + 8 && i <= NR; i++)
            if (pp != "" && raw[i] ~ rx) ok = 1
          if (!ok) printf "%s:%d: list read with per_page= and no --paginate or full-page refusal; page it, refuse a full page, or mark a newest-items read with a `# paged: <reason>` marker\n", FILENAME, ln[s]
          continue
        }
        code = t; sub(/[ \t]#.*$/, "", code)
        # What each variable was last set from: "capture" (unchecked), "checked" or "other".
        if (match(code, /(^|[ \t;&|(])((local|declare|export)[ \t]+(-[A-Za-z]+[ \t]+)?)?[A-Za-z_][A-Za-z0-9_]*=/)) {
          a = substr(code, RSTART, RLENGTH); sub(/^[ \t;&|(]+/, "", a); sub(/^(local|declare|export)[ \t]+(-[A-Za-z]+[ \t]+)?/, "", a); sub(/=$/, "", a)
          rest = substr(code, RSTART + RLENGTH)
          if (rest ~ /^"?\$\(/) {
            fallback = (code ~ /\|\|/ && code !~ /\|\|[ \t]*(\{([^}]*;)?[ \t]*)?(exit|return|continue|break|fail|tooling|die|refuse|unavailable)([ \t;}]|$)/)
            checked = ((code ~ /\|\|/ && !fallback) || code ~ /^[ \t]*(if|elif|while|until|!)[ \t]/ || code ~ /\$\?/)
            if (!checked && s < n && (st[s + 1] ~ /^[ \t]*(if[ \t]+)?(\[|\[\[|case|[A-Za-z_]*=)[^;]*\$\?/ || st[s + 1] ~ ("^[ \t]*(if|elif)[ \t]+![ \t]*jq[^<]*<<<[ \t]*\"?\\$\\{?" a "[^A-Za-z0-9_]") || st[s + 1] ~ ("^[ \t]*\\[\\[?[ \t]+-[nz][ \t]+\"?\\$\\{?" a "[^A-Za-z0-9_]"))) checked = 1
            state[a] = checked ? "checked" : "capture"
            # A `|| v=` fallback answers a failed read on purpose, so it is no bare capture,
            # but a later `jq -e` over it still needs the validation.
            bare = !(fallback && !checked)
            inner = rest; sub(/^"?\$\([ \t]*/, "", inner)
            while (inner ~ /^(command|builtin|env)[ \t]/) sub(/^[a-z]+[ \t]+/, "", inner)
            if (!checked && bare && !marked && inner ~ /^(gh|api|t3|ffmpeg|nvidia-smi)([ \t)]|$)/)
              printf "%s:%d: bare capture of %s with no `||` or status check; check the exit status, or mark a read whose failure is the answer with a `# read-checked: <reason>` marker\n", FILENAME, ln[s], inner ~ /^gh/ ? "gh" : substr(inner, 1, index(inner, " ") ? index(inner, " ") - 1 : length(inner))
          } else state[a] = "other"
        }
        if (code ~ /^[ \t]*(if|elif)[ \t]+!?[ \t]*jq[ \t]+(-[A-Za-z]+[ \t]+)*(-[A-Za-z]*e[A-Za-z]*|--exit-status)[ \t]/ && match(code, /<<<[ \t]*"?\$\{?[A-Za-z_][A-Za-z0-9_]*/)) {
          v = substr(code, RSTART, RLENGTH); sub(/^<<<[ \t]*"?\$\{?/, "", v)
          if (code ~ /^[ \t]*(if|elif)[ \t]+![ \t]*jq/) { if (state[v] == "capture") state[v] = "validated"; continue }
          if (state[v] == "capture" && !marked)
            printf "%s:%d: jq -e reads $%s, a capture whose status was never checked: jq exits 2 or 5 on an empty or broken capture and the else branch reads that as no; check the capture first, or mark it with a `# read-checked: <reason>` marker\n", FILENAME, ln[s], v
        }
      }
    }
  ' "$f") || { printf 'cannot read %s\n' "$f" >&2; exit 2; }
  if [ -n "$out" ]; then printf '%s\n' "$out"; rc=1; fi
done
exit $rc
