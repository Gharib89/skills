#!/usr/bin/env bash
# ship phase 0: is <issue> actionable, and can this account finish the run?
#
# Push permission first: every read-only call succeeds for an account that
# cannot push, so a wrong login stays invisible until the phase-9 merge answers
# 404 with the whole run already spent. Then the profile (headings, the Schema
# line against this ship's metadata.profile-schema, and the Host cross-check),
# then every not-actionable reason, collected rather than
# first-hit so the human reads one full stop report.
#
# Once the run holds the claim and the worktree, `preflight <issue>` collects
# `already claimed` plus `worktree exists` and exits 1. The profile is checked
# on every call, so an invalid one lands its own reason and a valid one lands
# nothing: a green profile is read out of that `ok: false` by elimination,
# exactly those two reasons and nothing beside them. A run that edits the
# profile mid-run re-validates it with `preflight none`, which has no issue to
# collect a claim, PR or branch reason from, so what is left in `reasons` is the
# profile's and the host's.
#
#   preflight <issue|none> [--unattended]
#   preflight <issue> --rework [--feedback]
#   preflight canary
#
# `canary` is the guard's proof, run as its own shell call before the run's
# first preflight: the merge-form guard refuses it in every form, so a refusal
# is the pass, and a canary that runs means the guard did not fire. It then
# prints {ok: false, reasons: ["guard not live: <detail>"]} and exits 1, the
# detail naming where this runtime wires the guard and how to make it fire
# (lib/runtime.sh), or `runtime unknown: <detail>` where the runtime cannot be
# told. It reads nothing and calls no host.
#
# `--rework` is the Rework run's admission, attended only and never on `none`
# (both a usage error). In place of the plain run's `already claimed`,
# `existing PR` and `existing branch` it admits the run only when the claim is
# the signed-in identity's and exactly one open PR closes the issue, its head the
# one `*-<n>` branch on origin; every other shape is one `not reworkable:
# <detail>` reason. A `*-<n>` worktree on that branch, clean and at the PR's
# head, is the one an ended attended run left: reused, not `worktree exists`.
# Admitted with no feedback thread and no feedback comment is `no feedback`,
# unless `--feedback` says the human gave the run text of its own. A feedback
# thread is an unresolved review thread opened by a writer (`writer: true`) or
# a login the profile's `## Reviewers` names (compared through
# `SHIP_LOGIN_NORM`; a reviewer bot holds no push grade), whose latest comment
# is not Ship's own (`ship_last` false), so a decline left open for the human
# is not one. Azure DevOps grades no writer (`writer: null`), so there only a
# `## Reviewers` login's thread is feedback. A
# feedback comment is an authoritative one (`writer: true`) with no Ship marker,
# posted after the head push: the push that put the PR's head at its sha.
#
# `none` as the issue argument is the task-spec run: there is no issue to read,
# so the issue block is skipped and `none` is the literal branch and worktree
# suffix. Every other check runs unchanged, bar the existing-branch one (two
# free-text runs are not the same run, so a `*-none` branch is no reason) and
# the worktree-exists one: without a slug it cannot name its own path, so
# `isolate` refuses the exact path instead.
#
# stdout: {host, repo, identity, profile, ok, reasons[], mentions[], mentioned_by[],
#          reviewers[], self_review_cap, subagent_limit, rework, warnings[], version}
#   reasons use the stop names verbatim, detail after a colon:
#   issue #<n> not found or unreadable · closed · is a pull request · already claimed · existing PR · existing branch
#   · worktree exists · not triaged: run /triage first · ready-for-human:
#   attended only · profile missing · profile invalid: <detail> · skill missing:
#   <detail> · skill off pin: <detail> · skills lock unreadable: <detail> ·
#   composes pin invalid: <detail> · not reworkable: <detail> · no feedback
#   · runtime unknown: <detail> (lib/runtime.sh) · guard not live: <detail>
#   (the canary only) · sandbox mode: cannot write <git dir>; <mode> (only on a
#   runtime that names a sandbox mode in lib/runtime.sh, when a probe write into
#   a git directory fails. On that runtime a failed host call is
#   host-unreachable, with <mode> after its detail)
#   warnings[] holds, on Claude Code outside a cloud sandbox, one line per
#   personal skill copy that shadows ship or a skill it composes and differs
#   from the project copy or cannot be compared with it (an identical copy is
#   not listed), and one line per merge call (`merge.sh`, `run-file.sh gate
#   admit`) no allow rule matches at the path ship runs it from; and, on every
#   runtime, one line per merged PR
#   that closes the issue (only an open one is `existing PR`): never a
#   reason, and the exit code is unchanged. `already claimed` with no `*-<n>`
#   branch on origin and no open closing PR says so after the assignee.
#   mentions[] lists live PRs that name the issue without closing it: context
#   for phase 1, and no kind of stop. mentioned_by[] is the same rows widened to
#   {number, kind: issue|pr, state}, so a run learns whether a mention is an
#   open issue or a merged PR without reaching for the host CLI; both lists
#   carry live cross-references only, open issues and open or merged PRs.
#   Preflight removes nothing: a run's own `cleanup` is the only teardown.
#   reviewers[] is one {name, review_on_push} row per reviewer block:
#   the copilot_code_review ruleset's true or false for the block posting under
#   the Copilot login, null for every other block and where the host could not
#   answer. It is the ruleset read the Trigger check rests on, reported for
#   the human; the review loop does not branch on it. self_review_cap is the
#   number of phase-4 self-review rounds the profile's `Self-review cap:` line
#   allows, read at column 0 under `## Reviewers` above its first `###` block
#   and outside a fence, 3 when the line is absent, and null with a
#   `profile invalid:` reason when its value is not a whole number of at least
#   1, or when there is no profile to read. subagent_limit is the minutes a
#   subagent call may run before the run stops it and dispatches it once more,
#   from the `Subagent limit:` line read the same way, 30 when it is absent,
#   null on the same terms or above 119. rework is null on a plain run, and on
#   a rework run {pr, branch, head_sha, worktree, threads[], comments[]}: the PR
#   being reworked, its head branch and sha, the reusable worktree's path or
#   null, the ids of its feedback threads, and its feedback comments
#   as {author, created_at, body}; null where no one PR was admitted: none or
#   several open, one unreadable or on another branch, origin, its threads, its
#   comments or its head push unreadable.
# exit: 0 actionable · 1 not actionable · 2 tooling, or host-unreachable
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }

usage='usage: preflight <issue|none> [--unattended] | preflight <issue> --rework [--feedback] | preflight canary'
ship_help "$usage" "$@"
if [ "${1:-}" = canary ]; then
  [ $# = 1 ] || ship_tooling "$usage"
  if g=$(ship_guard_home); then r="guard not live: $g"; else r="runtime unknown: $(ship_runtime)"; fi
  jq -cn --arg r "$r" '{ok: false, reasons: [$r]}'
  printf '%s\n' "$r" >&2
  exit 1
fi
ship_args "$usage" "issue|none" "$@"
n=$1; shift
unattended=false rework=false feedback=false
while [ $# -gt 0 ]; do
  case $1 in
    --unattended) unattended=true; shift ;;
    --rework) rework=true; shift ;;
    --feedback) feedback=true; shift ;;
    *) ship_tooling "unknown flag: $1" ;;
  esac
done
if $rework; then
  { [ "$n" = none ] || $unattended; } && ship_tooling "$usage"
elif $feedback; then
  ship_tooling "$usage"
fi

ship_load_host
identity=null
# Read before any host call, so every verdict, a host-unreachable one included,
# carries the version a run prints in its first reply.
shipv=$(ship_frontmatter "$SHIP_SCRIPTS/../SKILL.md" version)
unreachable() { # <detail>
  jq -cn --arg h "$SHIP_HOST" --arg r "$SHIP_REPO_SLUG" --argjson id "$identity" --arg d "$1" --arg v "$shipv" \
    '{host: $h, repo: $r, identity: $id, ok: false, reasons: ["host-unreachable: " + $d],
      mentions: [], mentioned_by: [], reviewers: [], version: $v}'
  printf 'host-unreachable: %s\n' "$1" >&2
  exit 2
}

# The sandbox mode this runtime needs, empty where it has none to set: a host
# call that fails under it names the mode, since a sandbox without network
# fails every call the same way (#1510).
mode=$(ship_sandbox_mode) || mode=''
missing=$(host_tooling_reasons)
[ -z "$missing" ] || unreachable "$(paste -sd';' <<<"$missing")"
me=$(host_identity) || unreachable "cannot read the signed-in identity${mode:+; $mode}"
identity=$(jq -n --arg m "$me" '$m')
push=$(host_can_push) || unreachable "cannot read repository permissions${mode:+; $mode}"
case $push in
  true) ;;
  unknown) echo "push permission could not be proven on $SHIP_HOST; the merge will tell" >&2 ;;
  *) unreachable "$me cannot push to $SHIP_REPO_SLUG; switch to the account with access" ;;
esac

root=$(ship_main_checkout) || ship_tooling "not inside a git checkout"
reasons=()
# The agent runtime decides which skill folder, install line and warnings
# apply, so a run whose runtime cannot be told apart stops here: a default would
# apply the wrong runtime's rules.
runtime=$(ship_runtime) || { reasons+=("runtime unknown: $runtime"); runtime=''; }
# A runtime with a sandbox mode to set has its git directories probed, the
# worktree's own and the common one, since a commit writes both: a sandbox that
# leaves them read-only fails the run's first commit, after the claim.
if [ -n "$mode" ]; then
  t=''; trap 'rm -f "$t"' EXIT
  for d in "$(git rev-parse --absolute-git-dir 2>/dev/null)" "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; do
    if ! t=$(mktemp "$d/ship-write-probe.XXXXXX" 2>/dev/null); then
      reasons+=("sandbox mode: cannot write $d; $mode"); break
    fi
    rm -f "$t"
  done
fi
reviewers='[]'
self_review_cap=null
subagent_limit=null

# shellcheck source=preflight.d/profile.sh
source "$(dirname "${BASH_SOURCE[0]}")/preflight.d/profile.sh"

# The skills ship loads as skills, from ship's own frontmatter:
# nothing else proves they are installed at their pins, so without this a run claims the
# issue and only discovers the absence at the phase that needs the skill.
# A read loop, not mapfile: the mechanics run wherever a consumer repo does,
# including macOS's Bash 3.2, where mapfile is not a builtin and, with no
# `set -e`, preflight would collect nothing and claim the issue anyway.
if [ -n "$runtime" ]; then
  while IFS= read -r reason; do
    reasons+=("$reason")
  done < <(ship_missing_skill_reasons "$here" "$(ship_frontmatter "$ship_skill" composes)")
fi

# On Claude Code, a personal copy of a composed skill (or of ship) wins over the
# project copy the lock describes, and a merge call no allow rule matches falls
# to the auto-mode classifier: report each as a warning, never a reason. A cloud
# sandbox has no personal folder, so both are skipped there. On Codex a personal
# skill shadows nothing, since the session lists every copy (runtime-map.md),
# and the allow rules are Claude Code's own settings, so both are skipped there.
warnings=()
if [ "$runtime" = claude-code ] && ! ship_cloud_sandbox; then
  while IFS= read -r warning; do
    warnings+=("$warning")
  done < <(ship_shadowed_skills "$here" "$(ship_frontmatter "$ship_skill" composes)" "${HOME:-/nonexistent}")
  while IFS= read -r warning; do
    warnings+=("$warning")
  done < <(ship_merge_allow_warnings "$here" "$(cd "$SHIP_SCRIPTS" && pwd)" "$(ship_user_config_dir claude-code)")
fi

# The issue itself, unless this is a task-spec run.
mentions='[]'; mentioned_by='[]'
if [ "$n" = none ]; then :
elif ! issue=$(host_issue_get "$n"); then
  reasons+=("issue #$n not found or unreadable")
else
  [ "$(jq -r .state <<<"$issue")" = open ] || reasons+=("closed")
  [ "$(jq -r .is_pr <<<"$issue")" = false ] || reasons+=("is a pull request")
  assignees=$(jq -r '.assignees | join(", ")' <<<"$issue")
  if ! $rework; then
    [ -z "$assignees" ] || reasons+=("already claimed: $assignees")
  elif [ -z "$assignees" ]; then
    reasons+=("not reworkable: not claimed")
  # Through `norm`: `az` and the tracker can spell one Entra login in different case.
  elif ! jq -e --arg m "$me" "$SHIP_HOLDS"'holds($m) and (.assignees | length) == 1' <<<"$issue" >/dev/null; then
    reasons+=("not reworkable: claimed by $assignees")
  fi

  rfa=$(ship_triage_label ready-for-agent); rfh=$(ship_triage_label ready-for-human)
  if jq -e --arg l "$rfa" '.labels | index($l)' <<<"$issue" >/dev/null; then :
  elif jq -e --arg l "$rfh" '.labels | index($l)' <<<"$issue" >/dev/null; then
    [ "$unattended" = false ] || reasons+=("ready-for-human: attended only")
  else
    reasons+=("not triaged: run /triage first")
  fi

  if linked=$(host_issue_linked_prs "$n") && jq -e '.closing and .mentions' >/dev/null 2>&1 <<<"$linked"; then
    # A merged closing PR on a reopened issue is history, not competing work.
    closing=$(jq -r '[.closing[] | select(.state == "open") | "#\(.number) (open)"] | join(", ")' <<<"$linked")
    $rework || [ -z "$closing" ] || reasons+=("existing PR: $closing")
    while IFS= read -r warning; do
      [ -z "$warning" ] || warnings+=("$warning")
    done < <(jq -r '.closing[] | select(.state != "open") | "closing PR #\(.number) (\(.state)) is not open: history, not competing work"' <<<"$linked")
    open_prs=$(jq -c '[.closing[] | select(.state == "open") | .number]' <<<"$linked")
    mentions=$(jq -c '[.mentions[] | select(.kind == "pr") | .number]' <<<"$linked")
    mentioned_by=$(jq -c '.mentions' <<<"$linked")
  elif $rework; then
    reasons+=("not reworkable: cross-references unreadable")
  else
    reasons+=("existing PR: cross-references unreadable, cannot prove none")
  fi
fi

# A free-text run has no number to match: its `<type>/<slug>-none` branch would
# collide with any earlier free-text run's, and two of those are not one run.
if [ "$n" != none ]; then
  br_read=true
  if ! br=$(git -C "$root" ls-remote --heads origin "*-$n" 2>/dev/null | awk '{print $2}' | sed 's|refs/heads/||' | paste -sd, -); then
    if $rework; then
      reasons+=("not reworkable: remote unreadable")
      open_prs=""
    else
      reasons+=("existing branch: remote unreadable, cannot prove none")
      br_read=false
    fi
  fi
  $rework || [ -z "$br" ] || reasons+=("existing branch: $br")
  # A bare claim still stops (a run claims before it pushes), but says it is bare.
  if ! $rework && [ -n "${assignees:-}" ] && $br_read && [ -z "$br" ] && [ "${open_prs:-}" = '[]' ]; then
    for i in "${!reasons[@]}"; do
      [ "${reasons[$i]}" != "already claimed: $assignees" ] \
        || reasons[i]+=" (no *-$n branch on origin, no open closing PR)"
    done
  fi
fi

# The Rework run's admission: the one open PR closing the issue, its head the one
# `*-<n>` branch on origin, and something to rework it from.
rework_json=null
# Both sides of the head-push compare pass this one check: the adapters owe the
# one UTC spelling, and a time spelled any other way would compare as text, so
# it is unreadable. `\z`, since `$` also matches before a trailing newline.
strict_utc='def strict_utc: if type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z")
  then . else error("not a UTC time") end; '
if $rework && [ -n "${open_prs:-}" ]; then
  case $(jq length <<<"$open_prs") in
    0) reasons+=("not reworkable: no open PR") ;;
    1) num=$(jq '.[0]' <<<"$open_prs")
       if ! pr=$(host_pr_get "$num") || ! head=$(jq -er .head_ref <<<"$pr"); then
         reasons+=("not reworkable: PR #$num unreadable")
       elif [ "$head" != "${br:-}" ]; then
         reasons+=("not reworkable: branch mismatch: PR #$num heads $head, origin has ${br:-no *-$n branch}")
       elif ! threads=$(host_pr_threads "$num") \
         || ! open_threads=$(jq -c --argjson rv "${rows:-[]}" "$SHIP_LOGIN_NORM"'
              ([$rv[].login | strings | norm]) as $bots
              | [.[] | select((.resolved | not) and (.ship_last | not)
                  and (.writer == true or ((.author // "" | norm) as $a | $bots | index($a))))
              | .id]' <<<"$threads"); then
         reasons+=("not reworkable: review threads unreadable")
       elif ! comments=$(host_pr_comments "$num") \
         || ! comments=$(jq -c --arg m "$SHIP_COMMENT_MARKER" "$strict_utc"'[.[]
              | select(.writer == true and ((.body // "") | contains($m) | not))
              | {author, created_at: (.created_at | strict_utc), body}]' <<<"$comments"); then
         reasons+=("not reworkable: PR comments unreadable")
       elif [ "$comments" != '[]' ] && ! pushed=$(host_pr_pushed_at "$num" "$head" "$(jq -r .head_sha <<<"$pr")" \
         | jq -Rre "$strict_utc"'strict_utc'); then
         reasons+=("not reworkable: head push unreadable")
       else
         # The head push is the cut-off: a comment older than it was already in
         # front of the run that pushed. Both sides count whole seconds, and a
         # comment stamped in the push's own second may predate it, so the
         # compare is strict.
         [ "$comments" = '[]' ] || comments=$(jq -c --arg p "$pushed" 'map(select(.created_at > $p))' <<<"$comments")
         [ "$open_threads$comments" != '[][]' ] || $feedback || reasons+=("no feedback")
         rework_json=$(jq -c --argjson t "$open_threads" --argjson c "$comments" \
           '{pr: .number, branch: .head_ref, head_sha, worktree: null, threads: $t, comments: $c}' <<<"$pr")
       fi ;;
    *) reasons+=("not reworkable: several open PRs: $(jq -r 'map("#\(.)") | join(", ")' <<<"$open_prs")") ;;
  esac
fi

container=$(ship_worktree_container)
for wt in "$container"/*-"$n"/; do
  # A no-issue run has no slug here; isolate checks its exact path instead.
  [ "$n" != none ] || break
  [ -d "$wt" ] || continue
  wt=${wt%/}
  if [ "$rework_json" != null ] && ship_worktree_at "$wt" "$(jq -r .branch <<<"$rework_json")" "$(jq -r .head_sha <<<"$rework_json")"; then
    rework_json=$(jq -c --arg w "$wt" '.worktree = $w' <<<"$rework_json")
  else
    reasons+=("worktree exists: $wt")
  fi
done

ok=true; [ "${#reasons[@]}" -eq 0 ] || ok=false
printf '%s\n' "${reasons[@]+"${reasons[@]}"}" | jq -cRs --arg h "$SHIP_HOST" --arg r "$SHIP_REPO_SLUG" \
  --argjson id "$identity" --arg p "$profile" --argjson ok "$ok" --argjson m "$mentions" \
  --argjson mb "$mentioned_by" --argjson rv "$reviewers" \
  --argjson sc "$self_review_cap" --argjson sl "$subagent_limit" --argjson rw "$rework_json" --arg v "$shipv" \
  --arg w "$(printf '%s\n' "${warnings[@]+"${warnings[@]}"}")" \
  '{host: $h, repo: $r, identity: $id, profile: $p, ok: $ok,
    reasons: (split("\n") | map(select(. != ""))), mentions: $m, mentioned_by: $mb,
    reviewers: $rv, self_review_cap: $sc, subagent_limit: $sl, rework: $rw,
    warnings: ($w | split("\n") | map(select(. != ""))), version: $v}'
$ok
