#!/usr/bin/env bash
# The Host fake: a third adapter at the host seam, answering from fixtures, so a
# generic mechanic is driven end to end as a script with no host behind it and
# no fake `gh` or `az` beneath a real adapter. Selected only through
# SHIP_HOST_ADAPTER, which `ship_load_host` sources in place of
# host/$SHIP_HOST.sh; host detection still runs, so the mechanic is invoked from
# a throwaway checkout whose origin names a host.
#
#   export SHIP_FAKE=<dir> SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
#   printf '%s\n' '{...}' > "$SHIP_FAKE/host_pr_get.1.json"
#   ( cd "$repo" && bash skills/ship-run/scripts/read-pr.sh 7 )
#   cat "$SHIP_FAKE/calls"
#
# The n-th call of a function answers from $SHIP_FAKE/<fn>.<n>.json, or from
# the nearest lower-numbered entry where <n> has none, so a sequence that runs
# out repeats its last entry. With no entry at or below <n> it answers from
# tests/host-fake/defaults/<fn>.json, the canonical answer per documented shape
# that tests/host-contract.test.sh holds to the `_lib.sh` contract comment; with
# neither it prints nothing and returns 0, which is a write that succeeded.
# A <fn>.<n>.fail marker makes that call return 1, printing the <fn>.<n>.json
# beside it where there is one (an adapter that fails with a body, such as
# reply's {replied:false, detail}), else {"status": <n>} from a
# <fn>.<n>.status beside it (the failure answer `ship_fail` reads), else
# nothing. A marker is an entry of the sequence like a fixture,
# so <fn>.1.fail alone fails every call and <fn>.1.fail with <fn>.2.json is one
# failure then an answer. A <fn>.<n>.delay holding a number of seconds makes that
# call sleep first, a host read that is slow (the nearest lower entry applies
# the same way), so a caller's bound on a read can be proven. A <fn>.<n>.advance
# holding a number of seconds adds it to $SHIP_FAKE/clock when that call returns,
# for a test whose `date` stub reads that file: a read that ends past a deadline
# with no sleep to race the read's bound.
#
# Every call appends one line to $SHIP_FAKE/calls: `<fn>`, then each raw
# argument after a tab, so an argument's own spaces (a PR title) stay inside
# it, and a newline inside one (a comment body) written as `\n`.
# Counters live in files, not variables, because a mechanic calls most reads in
# a command substitution, whose subshell would lose an increment.
# Sourced by a mechanic running `set -u`, where an unset SHIP_FAKE would fail
# inside a command substitution and read as a host that answered nothing: a
# failed source here is `ship_load_host`'s tooling error instead.
[ -d "${SHIP_FAKE:-}" ] || { echo "host-fake: SHIP_FAKE must name a directory" >&2; return 1; }
_host_fake_defaults=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/host-fake/defaults
# The host and repo `ship_load_host` resolved, so a test can assert which repo a
# mechanic's calls would have reached.
printf '%s %s\n' "${SHIP_HOST:-}" "${SHIP_REPO_SLUG:-}" > "$SHIP_FAKE/loaded"

_host_fake() { # <fn> <args...>
  local fn=$1 n i a; shift
  { printf '%s' "$fn"
    for a; do printf '\t%s' "${a//$'\n'/\\n}"; done
    printf '\n'
  } >> "$SHIP_FAKE/calls"
  n=$(( $(cat "$SHIP_FAKE/$fn.n" 2>/dev/null || echo 0) + 1 ))
  printf '%s' "$n" > "$SHIP_FAKE/$fn.n"
  i=$n
  while [ "$i" -gt 0 ]; do
    [ -f "$SHIP_FAKE/$fn.$i.delay" ] && { sleep "$(cat "$SHIP_FAKE/$fn.$i.delay")"; break; }
    i=$((i - 1))
  done
  [ -f "$SHIP_FAKE/$fn.$n.advance" ] \
    && echo $(( $(cat "$SHIP_FAKE/clock") + $(cat "$SHIP_FAKE/$fn.$n.advance") )) > "$SHIP_FAKE/clock"
  i=$n
  while [ "$i" -gt 0 ]; do
    if [ -f "$SHIP_FAKE/$fn.$i.fail" ]; then
      if [ -f "$SHIP_FAKE/$fn.$i.json" ]; then cat "$SHIP_FAKE/$fn.$i.json"
      elif [ -f "$SHIP_FAKE/$fn.$i.status" ]; then
        printf '{"status":%s}\n' "$(cat "$SHIP_FAKE/$fn.$i.status")"
        # The status a real adapter's `_gh` leaves for `ship_poll_read`.
        [ -z "${SHIP_HTTP_STATUS_FILE:-}" ] || cat "$SHIP_FAKE/$fn.$i.status" > "$SHIP_HTTP_STATUS_FILE"
      fi
      return 1
    fi
    [ -f "$SHIP_FAKE/$fn.$i.json" ] && { cat "$SHIP_FAKE/$fn.$i.json"; return 0; }
    i=$((i - 1))
  done
  [ -f "$_host_fake_defaults/$fn.json" ] && cat "$_host_fake_defaults/$fn.json"
  return 0
}

# The same function set as host/github.sh and host/ado.sh, which
# tests/host-contract.test.sh asserts.
for _fn in host_tooling_reasons host_tooling_install host_identity host_can_push \
  host_copilot_login host_copilot_review_on_push \
  host_issue_get host_issue_comments host_repo_recent_comments host_issue_blockers_open host_issue_subissues_open host_issue_linked_prs \
  host_issue_assign host_issue_unassign host_issue_add_label \
  host_issue_remove_label host_issue_comment host_issue_close host_issue_create \
  host_issue_body host_issue_set_body \
  host_issues_open host_issues_ready \
  host_pr_create_body host_pr_create_cmd host_pr_get host_pr_for_branch host_pr_checks host_check_job host_check_rerun host_pr_reviews \
  host_pr_threads host_pr_comments host_pr_pushed_at host_pr_reviewer_blocked host_workflow_runs host_run_denials host_pr_native_activity \
  host_pr_request_review host_pr_requested_at host_pr_comment host_pr_set_body host_pr_set_title host_pr_reply_thread \
  host_pr_thread_create host_pr_resolve_thread host_pr_merge host_prs_open host_branch_protections; do
  eval "$_fn() { _host_fake $_fn \"\$@\"; }"
done
unset _fn
