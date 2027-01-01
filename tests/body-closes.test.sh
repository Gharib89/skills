#!/usr/bin/env bash
# ship_body_closes: the closing-keyword test both hosts read.
# The function is sourced and asserted on as strings: no call here reaches a host.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source skills/ship-run/scripts/_lib.sh

says() { ship_body_closes "$1" "$2" && echo yes || echo no; }

check "reads a plain closing line"        yes "$(says 'Closes #76' 76)"
check "reads a multi-issue closing line"  yes "$(says 'Closes #75, #76' 76)"
check "ignores another issue's line"      no  "$(says 'Closes #75' 76)"
check "ignores an inline-code mention"    no  "$(says 'the body carries `Closes #76`' 76)"

# A code span opens mid-line, where the line-oriented fence pass cannot see it,
# and closes on a run as long as the one that opened it. A span running over
# lines is that rule at length three.
body=$(printf 'as in ```md\nCloses #76\nend``` above\n')
check "ignores a multi-line code span"    no  "$(says "$body" 76)"
check "ignores a longer-run code span"    no  "$(says 'as in ````Closes #76```` above' 76)"

# The same shape with the closing run at column 0 is not a span: a fenced code
# block interrupts a paragraph (CommonMark 4.5), so the run opens a fence, the
# span never closes, and "Closes #76" renders as visible paragraph text. The
# host registers that keyword, so this body does claim the issue.
body=$(printf 'as in ```md\nCloses #76\n``` above\n')
check "reads a keyword left visible by a fence interrupting a paragraph" \
  yes "$(says "$body" 76)"

# A backtick-fenced example is a mention, not a claim: the behaviour the jq
# strip already had, kept when the fence rule moved to SHIP_AWK_FENCE.
body=$(printf 'An example:\n\n```md\nCloses #76\n```\n')
check "ignores a backtick-fenced example" no "$(says "$body" 76)"

# A tilde fence is a fence too, so host_pr_create_body no longer reads an example as
# a body that already claims the issue and skips placing the real closing line.
body=$(printf 'An example:\n\n~~~md\nCloses #76\n~~~\n')
check "ignores a tilde-fenced example" no "$(says "$body" 76)"

# The real line below a fenced example still counts.
body=$(printf '~~~md\nCloses #75\n~~~\n\nCloses #76\n')
check "reads a real line under a fenced example" yes "$(says "$body" 76)"

# ship_body_claims refuses on the answer, so a test that could not run (awk or jq
# failing) exits 2 and is never read as "does not close".
claims() { ( ship_body_claims "$1" "$2" >/dev/null 2>&1 ); echo $?; }
check "claims: a body that closes it" 0 "$(claims 'Closes #74' 74)"
check "claims: a body that does not" 1 "$(claims 'Part of #74' 74)"
check "claims: an open fence is read, not a failure" 1 "$(claims $'```\nCloses #74' 74)"
check "claims: awk failing" 2 "$(awk() { return 2; }; claims 'Closes #74' 74)"
check "closing line: awk failing is no empty answer" 2 "$(awk() { return 2; }; ship_body_closing_line 'Closes #74' >/dev/null; echo $?)"
# No temp file stands between the body and awk: a full disk would read as "no".
big="Closes #74"$'\n'$(printf '%090000d' 0)
check "claims: no temp file can be written" 0 "$(trap '' XFSZ; ulimit -f 0; claims "$big" 74)"

# --- every form GitHub closes an issue on (#1738) ----------------------------
# Probed on Gharib89/ship-fixture, PR body and commit subject alike: whitespace
# is needed after the colon and allowed before it, GH-n and owner/repo#n match in
# any case, and the https issue URL counts.
on_github() { ( SHIP_HOST=github SHIP_REPO_SLUG=Own-er/re.po; "$@" ); }
line() { ship_body_closing_line "$1"; }
u=https://github.com/own-er/re.po/issues
for t in 'Closes #74' 'Closes: #74' 'closes : #74' 'not fixed: #74' 'Closes own-er/re.po#74' 'Closes: OWN-ER/RE.PO#74' \
  "Closes $u/74" "Closes: $u/74" "Closes $u/74#issuecomment-1" 'Closes https://github.com/own-er/re.po/pull/74' \
  "Closes [#74]($u/74)" "Closes: [the parent]($u/74)" "Closes <$u/74>" \
  'Closes GH-74' 'Closes: gh-74' 'Closes: #75, #74' 'Closes GH-75 and #74'; do
  check "'$t' closes 74" yes "$(on_github says "$t" 74)"
  check "'$t' is the closing line" "$t" "$(on_github line "x"$'\n'"$t"$'\n'"y")"
done
for t in 'Closes other/repo#74' 'Closes: x/own-er/re.po#74' 'Closes own-er/rexpo#74' 'Closes https://github.com/other/repo/issues/74' \
  'Closes https://github.com/own-er/rexpo/issues/74' 'Closes:#74' 'Closes:GH-74' "Closes:$u/74" \
  'Closes [#74](https://github.com/other/repo/issues/74)' 'Closes [x] #74' 'Closes (#74)' $'Closes:\n#74' $'## What this does not fix:\n\n#74 stays open'; do
  check "'$t' does not close 74" no "$(on_github says "$t" 74)"
  check "'$t' is no closing line" "" "$(on_github line "$t")"
done
for t in 'Closes: #740' 'Closes own-er/re.po#740' "Closes $u/740" 'Closes GH-740'; do
  check "'$t' does not close 74" no "$(on_github says "$t" 74)"
done
for t in 'Closes: #74' 'Closes own-er/re.po#74' "Closes $u/74" 'Closes GH-74' "Closes <$u/74>"; do
  check "'$t' in a code span is a mention" "no " "$(on_github says "the \`$t\` line" 74) $(on_github line "the \`$t\` line")"
  check "'$t' in a fence is a mention" "no " "$(on_github says $'```\n'"$t"$'\n```' 74) $(on_github line $'```\n'"$t"$'\n```')"
done

# With no GitHub repo known the prefix and URL forms do not match, silently.
no_host() { ( unset SHIP_HOST SHIP_REPO_SLUG; "$@" 2>&1 ); }
on_ado() { ( SHIP_HOST=ado SHIP_REPO_SLUG=own-er/re.po; "$@" 2>&1 ); }
for on in no_host on_ado; do
  check "$on: the forms naming a repo do not match" "no no" "$($on says 'Closes own-er/re.po#74' 74) $($on says "Closes $u/74" 74)"
  check "$on: nor are they a closing line" "" "$($on line $'Closes own-er/re.po#74\n'"Closes $u/74")"
  check "$on: the colon and GH-n forms do" "yes yes" "$($on says 'Closes: #74' 74) $($on says 'Closes GH-74' 74)"
done

# A title lands as a commit subject, where GitHub reads through backticks.
titled() { ( ship_title_claims "$1" "$2" >/dev/null 2>&1 ); echo $?; }
check "title: a closing form" 0 "$(titled 'fix: closes: #74' 74)"
check "title: a code span does not shield it" 0 "$(titled 'fix: quote `Closes #74`' 74)"
check "title: a mention" 1 "$(titled 'fix: part of #74' 74)"
check "title: jq failing is no answer" 2 "$(jq() { return 5; }; titled 'fix: x' 74)"

check "every issue a body closes, once each, in order" "12 187 75 74 9" \
  "$(on_github ship_body_closed_issues $'Closes #12, see #3\nfiled, not fixed: #187 and `Closes #4`\nresolves GH-75, #74\nfixes own-er/re.po#9, #12' | paste -sd' ' -)"
check "a body closing nothing lists nothing" "" "$(on_github ship_body_closed_issues 'Part of #74')"

# A body over the 128 KiB Linux allows one argument (MAX_ARG_STRLEN), as a large
# `## Screenshots` section makes it: read, not failed (#1747).
big=$(printf 'Closes #74\n\n## Screenshots\n\n'; printf '%0200000d\n' 0)
check "a large body's closing line counts" "yes no" "$(says "$big" 74) $(says "$big" 75)"
check "and is printed" "Closes #74" "$(on_github ship_body_closing_line "$big")"
check "and its issue listed" 74 "$(on_github ship_body_closed_issues "$big")"

finish
