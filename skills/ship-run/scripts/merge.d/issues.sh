#!/usr/bin/env bash
# merge: the issue steps, from which issue the PR closes to the claims freed after it. Sourced by ../merge.sh, never run.
# shellcheck disable=SC2034,SC2154 # variables the sourcing script sets and reads

# The PR's body names what the host closes, so it is read against the issues this
# call names, before the merge call (#1734). An open PR whose body, or whose
# title, the squash subject, closes the parent under `--closes` is
# `closes-parent`; no other refusal reads the title. A body that closes some issue but
# not the one this call would close is `closes-other`: a split run's forgotten or
# mistyped flag. That one holds for an already-merged PR as well, whose re-run
# would close the wrong issue itself. A body with no closing line passes: on
# Azure DevOps the work item links the PR and the body need carry none.
refuse_wrong_close() {
  local body line reword again target=${closes:-$issue}
  [ "$issue" != none ] || return 0
  body=$(jq -r '.body // ""' <<<"$prj") || ship_tooling "cannot read PR $pr's body"
  reword="reword the body with update-pr-body"
  again="re-run ci-wait $pr --save $run_id, then come back to the merge gate for gate summary"
  [ "$state" != merged ] || again="then merge again"
  if [ -n "$closes" ] && [ "$state" != merged ] && ship_body_claims "$body" "$issue"; then
    ship_refuse "closes-parent: the body of PR $pr closes #$issue, which stays open under --closes $closes" "$reword, prose such as \"closed #$issue\" included, $again"
  fi
  if [ -n "$closes" ] && [ "$state" != merged ] && ship_title_claims "$title" "$issue"; then
    ship_refuse "closes-parent: the title of PR $pr closes #$issue, which stays open under --closes $closes" "reword the title with update-pr-title, backticks being no shield in a commit subject, $again"
  fi
  line=$(ship_body_closing_line "$body") || ship_tooling "cannot read the closing lines of PR $pr"
  [ -n "$line" ] || return 0
  ship_body_claims "$body" "$target" && return 0
  ship_refuse "closes-other: the body of PR $pr closes another issue, not #$target: $line" "a split run merges with --closes <sub-issue>, the issue the PR closes; otherwise $reword so it closes #$target or no issue, $again"
}

# close_linked <issue>: give the host's automation a beat to close it, then close
# it explicitly. Sets `issue_closed`.
close_linked() {
  for _ in 1 2 3; do
    [ "$(host_issue_get "$1" | jq -r .state)" = closed ] && issue_closed=true && break
    sleep 2
  done
  if [ "$issue_closed" = false ]; then
    host_issue_close "$1" >/dev/null 2>&1
    [ "$(host_issue_get "$1" | jq -r .state)" = closed ] && issue_closed=true
  fi
}

# free_issues <issue>...: release this identity's claim on each and strip its
# ready-for-agent. `released` and `rfa_removed` end true only when that holds
# for every one.
free_issues() {
  local me rfa n freed nf
  me=$(host_identity) || me=""
  rfa=$(ship_triage_label ready-for-agent)
  released=true; rfa_removed=true
  for n; do
    freed=false
    if [ -n "$me" ]; then
      # Through `norm`: `az` and the tracker can spell one Entra login in different case.
      if host_issue_get "$n" | jq -e --arg m "$me" "$SHIP_HOLDS"'holds($m)' >/dev/null; then
        host_issue_unassign "$n" "$me" >/dev/null 2>&1
      fi
      host_issue_get "$n" | jq -e --arg m "$me" "$SHIP_HOLDS"'holds($m) | not' >/dev/null && freed=true
      # The claim's nonce (manage-issue) goes with it, so a stale one cannot
      # release a later claim of this identity from this checkout.
      if [ "$freed" = true ] && nf=$(ship_claim_nonce_file "$n" "${wt:-.}"); then rm -f "$nf"; fi
    fi
    [ "$freed" = true ] || released=false
    host_issue_remove_label "$n" "$rfa" >/dev/null 2>&1
    ship_issue_lacks_label "$n" "$rfa" || rfa_removed=false
  done
}

# read_parent: a split run's parent, read last so a close the squash message
# caused shows. Sets `parent_open`.
read_parent() {
  if [ "$(host_issue_get "$issue" | jq -r .state)" = open ]; then parent_open=true
  else echo "parent #$issue does not read open after the merge: look at it, merge reopens nothing" >&2; fi
}
