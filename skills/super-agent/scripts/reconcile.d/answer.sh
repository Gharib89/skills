# The answer of `reconcile`, sourced by it once its write is done: it runs
# `status` over the ledger it wrote and prints every list the pass gathered on one
# JSON line, then the text section: the whole chat message for the wake,
# `status.block` when a row changed, else the no-change line (`status.no_change`),
# else `Status failed: <error>`. The super agent posts it as printed and adds nothing.
# After status it polls the need threads (`need-thread.sh poll`): `need_threads` carries the
# lines that poll tells (an answer recorded or refused, a late answer dropped, or "need threads
# not read" when the poll fails), and `escalate` its owed rows, `need-answered` and
# `need-thread-cleanup`.

# shellcheck disable=SC2154  # ledger, doc, status_flags and the lists come from reconcile.sh and _lib.sh

source "$(dirname "${BASH_SOURCE[0]}")/../lib/posture.sh" || sa_tooling "cannot source lib/posture.sh"

# reconcile_outcomes: leaves $outcomes, a map from each triage entry owing cleanup to what its
# issue shows now (`closed`, `ready`, `parent`, `needs-info` or `none`; null with an
# `issue-unreadable` error when the read failed or lacks a field the outcome needs: its
# state, its labels array and, for an open one with no ready label, its sub-issue count),
# so cleanup need not re-read the issue.
reconcile_outcomes() {
  local k repo n issue outcome
  outcomes='{}'
  while IFS=$'\t' read -r k repo n; do
    issue=$(issue_read "$repo" "$n") || issue=''
    outcome=$(jq -r 'if (.state | type) != "string" or (.labels | type) != "array" then empty
      elif .state == "closed" then "closed"
      elif any(.labels[].name; IN("ready-for-agent", "ready-for-human")) then "ready"
      elif (.sub_issues_summary.total | type) != "number" then empty
      elif .sub_issues_summary.total > 0 then "parent"
      elif any(.labels[].name; . == "needs-info") then "needs-info" else "none" end' <<<"$issue" 2>/dev/null)
    if [ -n "$outcome" ]; then
      outcomes=$(jq -c --arg k "$k" --arg o "$outcome" '.[$k] = $o' <<<"$outcomes")
    else
      outcomes=$(jq -c --arg k "$k" '.[$k] = null' <<<"$outcomes")
      unreadable "$k" "$k"
    fi
  done < <(jq -r '.entries[]? | select(.kind == "triage" and (.stage == "settled" or .stage == "closed") and .cleanup_owed == true) | [.key, .repo, .number] | @tsv' <<<"$doc")
}

reconcile_answer() {
  local status skill outcomes nt
  reconcile_outcomes
  # The write above already recorded the once-only lists as offered, so a failed
  # status is carried as `status.error`, never in place of this answer.
  status=$(bash "$(dirname "${BASH_SOURCE[0]}")/../status.sh" --ledger "$ledger" ${status_flags[@]+"${status_flags[@]}"} 2>/dev/null) \
    || status=$(jq -ce '{error}' <<<"$status" 2>/dev/null) || status='{"error":"status.sh failed"}'

  # The need threads, read once the ledger is free: an answer recorded or a late one dropped
  # (`need_threads`) and the rows owed for them, which `escalate` carries.
  # A failed poll is said, never read as nothing owed.
  nt=$(bash "$(dirname "${BASH_SOURCE[0]}")/../need-thread.sh" --ledger "$ledger" ${fleet:+--fleet "$fleet"} poll) \
    || nt=$(jq -cn --arg e "$(jq -r '.error // empty' <<<"$nt" 2>/dev/null)" \
      '{new: ["need threads not read: need-thread.sh poll failed" + (if $e == "" then "" else ": " + $e end)], owed: []}')

  # The ledger goes in on stdin: one argument over 128 KiB (MAX_ARG_STRLEN) fails with "Argument list too long".
  skill=$(sa_skill_stale)
  jq -c --arg l "$ledger" --argjson n "$checked" --argjson e "$entries" --argjson errs "$errors" --argjson st "$stalled" --argjson wk "$woke" --argjson uq "$unqueued" --argjson rd "$ready" --argjson dr "$dropped" --argjson pd "$parents_done" --argjson rem "$reminders" --argjson sdue "$steered_due" --argjson sk "$skill" --argjson oc "$outcomes" --argjson status "$status" --argjson nt "$nt" "$sa_jq_norm"'
    . as $d |
    def pick($stage; f): [$e[] | select(.stage == $stage and (.owner_run | not)) | f];
    def entries: [$d.entries[]?];
    # A need for the reason of the row, a need recorded before reason words were required, or
    # an acknowledge mark for the reason (one whose stage lapsed is gone by now) silences it.
    def needed($k; $r): [($d.needs // [])[] | select((.key | norm_repo) == ($k | norm_repo) and (.reason == null or .reason == $r))]
      + [($d.acks // [])[] | select((.key | norm_repo) == ($k | norm_repo) and .reason == $r)] | length > 0;
    {ledger: $l, checked: $n,
     entries: [$e[] | {key, from, stage, stalls, observed}],
     launching: [entries[] | select(.stage == "launching") | {key, since: .launched_at}],
     stalled: $st,
     settled: pick("settled"; {key, thread, worktree, kind}),
     closed: pick("closed"; {key, thread, worktree, reason}),
     at_rest: pick("at-rest"; {key, thread}),
     woke: $wk,
     ready: $rd,
     dropped: $dr,
     unqueued: $uq,
     parents_done: $pd,
     cleanup: [entries[] | select((.stage == "settled" or .stage == "closed") and .cleanup_owed == true)
       | {key, thread, worktree, kind: (.kind // "ship"), stage, environment_id: (.environment_id // null)}
         + (if .kind == "triage" then {outcome: $oc[.key]} else {} end)],
     verify: [entries[] | select((.kind // "ship") == "ship" and .verify_owed == true and (.stage == "merged" or .stage == "settled"))
       | {key, repo, number, pr: .observed.pr.number, stage}],
     escalate: ([entries[]
       | (if .stage == "settled" or .owner_run == true then null
          elif .stage == "closed" then
            (if .cleanup_owed == true then {reason: (if .observed.pr.state == "closed" then "pr-closed" else "issue-closed" end), detail: null} else null end)
          elif (.observed.pending // 0) > 0 then {reason: "permission-hold", detail: .observed.pending}
          elif .error != null then {reason: "fault", detail: .error}
          elif .needs_owner != null then {reason: "needs-owner", detail: .needs_owner}
          elif (.key as $k | any($sdue[]; .key == $k)) then {reason: "owner-steered", detail: "at rest after your message: watch or take?"}
          elif .stage == "at-rest" and (.stalls // 0) >= 3 then {reason: "stall-cap", detail: .stalls}
          else null end) as $r
       | select($r != null and (needed(.key; $r.reason) | not)) | {key, thread, reason: $r.reason, detail: $r.detail}]
       + $rem + $nt.owed),
     need_threads: $nt.new,
     errors: $errs, skill: $sk, status: $status}' <<<"$doc" || return
  # The text section, the whole chat message for this wake (`wake_text`, lib/posture.sh).
  jq -r "$sa_jq_wake_text"'wake_text' <<<"$status"
}
