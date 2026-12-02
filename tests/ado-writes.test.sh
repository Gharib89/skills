#!/usr/bin/env bash
# Azure DevOps writes (#1481): a PR title or description starting with `@` is
# posted as written, because az reads an `@<path>` argument's value from that
# file, so both go out in a request body file instead of an argument; and a
# rejected write reports the HTTP status of its last attempt, which az prints
# only in its --debug log, so `status: null` means no answer came back. A fake
# `az` on PATH records each call's argv and the `--body` file's text, and fails
# the way az does when FAKE_AZ_FAIL names a status.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT
export ARGV_LOG=$work/argv BODY_LOG=$work/body
cat > "$work/az" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$ARGV_LOG"
prev=
for a in "$@"; do
  case $prev in --body|--in-file) cat "${a#@}" >> "$BODY_LOG" ;; esac
  prev=$a
done
if [ -n "${FAKE_AZ_FAIL:-}" ]; then
  [ "$FAKE_AZ_FAIL" = none ] || printf 'DEBUG: urllib3.connectionpool: https://dev.azure.com:443 "PATCH /x?api-version=7.1 HTTP/1.1" %s 42\nINFO: Response status: %s\n' \
    "$FAKE_AZ_FAIL" "$FAKE_AZ_FAIL" >&2
  echo 'ERROR: rejected' >&2
  exit 1
fi
echo '{"id": 41, "comments": [{"id": 1}]}'
FAKE
chmod +x "$work/az"
PATH=$work:$PATH

SHIP_ORG_URL=https://dev.azure.com/org SHIP_PROJECT=proj SHIP_REPO=repo
source skills/ship-run/scripts/_lib.sh
source skills/ship-run/scripts/host/ado.sh
sleep() { :; }

printf '@%s/secret.md\nsecond line\n' "$work" > "$work/body.md"
printf 'file text that must not leak\n' > "$work/secret.md"
title="@$work/secret.md"
reset() { : > "$ARGV_LOG"; : > "$BODY_LOG"; unset FAKE_AZ_FAIL; }

reset
host_pr_set_title 7 "$title"; check_rc "set_title succeeds" 0 $?
check "set_title: the title is in the request body as written" "$title" "$(jq -r .title "$BODY_LOG")"
check "set_title: no argument carries the title" "" "$(grep -Fx -- "$title" "$ARGV_LOG")"

reset
host_pr_set_body 7 "$work/body.md"; check_rc "set_body succeeds" 0 $?
check "set_body: the description is in the request body as written" "$(cat "$work/body.md")" "$(jq -r .description "$BODY_LOG")"
check "set_body: no argument carries the description" "" "$(grep -F -- "@$work/secret.md" "$ARGV_LOG" | grep -vx -- "@$BODY_LOG")"

# No temp file is left behind, success or failure, even with function tracing on
# (`bash -T`), where a callee's RETURN trap replaces its caller's.
mkdir "$work/tmp"; set -T
TMPDIR=$work/tmp host_pr_set_title 7 t
export FAKE_AZ_FAIL=500; TMPDIR=$work/tmp host_pr_set_body 7 "$work/body.md" >/dev/null; unset FAKE_AZ_FAIL
set +T
check "no temp file is left behind" "" "$(ls -A "$work/tmp")"
reset

failing() { # <fn> <args...>: the fn's stdout and exit code under a rejected write
  reset; export FAKE_AZ_FAIL=$FAIL; out=$("$@"); rc=$?
}
for fn in "host_pr_set_title 7 t" "host_pr_set_body 7 $work/body.md" "host_issue_comment 7 hi" \
          "host_issue_set_body 7 $work/body.md" "host_pr_comment 7 $work/body.md"; do
  FAIL=409 failing $fn
  check_rc "${fn%% *}: a rejected write fails" 1 $rc
  check "${fn%% *}: reports the HTTP status" "409" "$(jq -r .status <<<"$out")"
  FAIL=none failing $fn
  check "${fn%% *}: no response, no status" "null" "$(jq -r '.status' <<<"$out")"
done

# A reply never retries: a slow success read as a failure would post it twice.
host_identity() { echo me; }
_thread_raw() { echo '{"comments": [{"id": 3}]}'; }
reset; export FAKE_AZ_FAIL=401; out=$(host_pr_reply_thread 7 9 "$work/body.md"); rc=$?
check_rc "reply_thread: a rejected write fails" 1 $rc
check "reply_thread: reports the HTTP status" "401" "$(jq -r .status <<<"$out")"

finish
