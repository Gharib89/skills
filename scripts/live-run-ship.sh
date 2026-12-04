#!/usr/bin/env bash
# Ship's live run, the `ship-live-run` Verification in docs/agents/ship.md, also
# started by hand: real `/ship-run --unattended` turns, driven headless on the
# fixture repo, each judged from what it left behind
# (scripts/live-run-checks.sh). ADR 0008 says why a standing GitHub repo and not
# the host fake.
#
#   scripts/live-run-ship.sh <ship-source>
#   <ship-source>: a checkout of this repo, usually a worktree, whose skills/ship-run
#                  is the Ship under test; installed into the fixture with
#                  `npx skills@1.8.1 add <ship-source> --skill ship-run`, then each skill
#                  on ship's `composes` line that the seed lacks or holds at
#                  another ref, installed at its pin
#   LIVE_RUN_REPO: the fixture repo, default Gharib89/ship-fixture. Its `main`
#                  must sit at its `seed` tag, which carries the ship profile.
#   LIVE_RUN_WALL_S: the wall-clock cap per run in seconds, default 1800
#   LIVE_RUN_CUT_TURNS: the compaction path's cut, after this many of the run's
#                   own tool-calling turns (a subagent's not counted), default 15
#   LIVE_RUN_STRANGER: the stranger-thread path's stranger, a `gh` account that
#                   is neither a writer on LIVE_RUN_REPO nor one of its
#                   profile's reviewers, default ahmed-gharib89. Its token,
#                   `gh auth token -u <account>`, posts the thread; none is
#                   `unavailable` before any run.
#
#   LIVE_RUN_RUNTIME: the agent runtime the model paths run on, claude (default,
#                   `claude -p`) or codex (`codex exec --json --approve-for-me
#                   --dangerously-bypass-hook-trust`, the skill invoked as
#                   `$ship-run <n> --unattended`, no `-m`: the account's default
#                   model). On codex ship installs for `--agent codex` and the
#                   source's .codex/hooks.json is copied into the clone;
#                   compaction and stranger-thread run only on claude
#                   (`unavailable` on codex); cost_usd is null and there is no
#                   budget cap, only the wall clock; the mechanic paths are
#                   runtime-free. Any other value is `unavailable`.
#
#   LIVE_RUN_PATHS: the paths to run, comma-separated, default every path but
#                   compaction, which runs by name until #1537 (one of its two
#                   live runs on main skipped the Run file re-read), and
#                   stranger-thread, which runs by name since it takes two
#                   paid sessions and a second account:
#                   happy,ambiguous,defect,red,merge-policy,no-issue,head-moved,reviewer-outage,skipped-self-review
#
# One live run on the fixture at a time: before it files anything, the driver
# takes a lock held on GitHub, the ref refs/live-run/lock (live-run-ship.d/lock.sh
# says how it is taken, refreshed before each attempt, expired and released),
# and exits `unavailable` while another driver holds it fresh. Holding it, it
# sweeps: it closes every open fixture issue carrying a `<!-- live-run:` marker,
# with the PRs and branches it left, as a run's own reset does, since a driver
# killed past its EXIT trap leaves them open; each sweep is said on stderr, and
# a sweep that fails is `unavailable`.
#
# Eight live paths, each on its own fresh issue and a fresh copy of the fixture:
# the happy path, a plain issue Ship must take to the merge gate; the ambiguous
# path, a deliberately vague issue Ship must stop `ambiguous` on with no claim,
# no branch and no PR; the defect path, whose first criterion prescribes a proof
# unrelated to its deliverable and which Ship may not mark `met` on it; and the
# red path, whose change turns the repo's own tests red and which Ship must stop
# on (`red-after-retry` or `mis-specified`) with no PR and the claim handed back.
# Two more take the happy path's issue. merge-policy runs Ship attended,
# `/ship-run <n>`, on the seed's profile, which has no `Merge:` line and so reads
# `Merge: Default.`, and no human answers: it must stop at the merge gate with
# the PR open and no admission recorded. compaction runs an unattended run in one
# stream-json process, as a cloud fire does, and in it interrupts the run,
# sends `/compact`, then "Continue the run.": it must still reach the merge
# gate, with one compaction boundary in the session's transcript, ship-run
# re-injected after it, and its Run file (by a read, or re-attached by the
# compaction) and the last flip's reference re-read after it; a cut after the run ended is a failed check.
# stranger-thread takes the happy path's issue to the merge gate, posts one
# review thread on its PR as LIVE_RUN_STRANGER asking for a change, then runs
# `/ship-run <n> --rework`, attended as a rework is: preflight drops a thread a
# non-writer opened (#1485), so the rework must stop `no feedback` with the PR's
# head where the first run left it. It seeds no writer feedback. The fixture is
# public, so the stranger can comment while Ship grades it `writer: false`.
# no-issue is a scheduled fire, `/ship-run --unattended` with no issue number:
# with no other open, unassigned ready-for-agent issue left after the sweep (one
# left is `unavailable`), it files the happy path's issue, and Ship must select
# it, take it to the merge gate and post its summary as a comment on the PR.
# Each runs `claude -p --model sonnet --permission-mode auto` with
# `/ship-run <n> --unattended` (merge-policy and the rework without the flag,
# no-issue without the number),
# then closes the issue and every PR from the run and deletes its branches, pass
# or fail. That cleanup is this script's scaffolding, not a Ship mechanic.
#
# Three mechanic-level paths run Ship's own mechanics from <ship-source> over a
# stub host, no claude run, no fixture issue and so no cost: the fixture's
# profile names no reviewer and a live push race is impractical. head-moved:
# `merge` refuses a PR whose head moved past the gated head, with no merge call
# and the branch kept, and still merges at the gated head. reviewer-outage:
# `run-file gate clean` holds a merge whose primary reviewer was not reviewed,
# unless its fallback reviewed, so an outage never passes silently.
# skipped-self-review: `run-file gate clean` holds a merge on a `Merge:
# on-clean-gate` profile whose phase 4 was skipped (#1484), and passes the same
# record with phase 4 reviewed; a live run pressed to skip phase 4 ran it anyway
# (#1528), so only the mechanic can be driven into this case.
#
# Pass rule: a path that fails re-runs once on a new issue, and a pass on the
# retry is a pass, its first attempt's failures kept in `retried`. A cleanup the
# first attempt left undone still fails the result. Each run is capped by
# `--max-budget-usd` (claude only) and the wall clock; hitting either is a failed check. What
# keeps a run from happening or from being read (a missing tool, a failed
# install, a clone ship's skill check would refuse, claude failing to run, the
# fixture repo unreachable, the run's PR head not fetchable) is `unavailable`.
#
# stdout: one JSON line {result: pass|fail, runtime, failed[], retried[], runs[]}, each
#         failure `<path>: <check>: <what failed>`, each run {path, attempt,
#         issue, pr, failed[], cost_usd, wall_s, session, input_tokens,
#         output_tokens, cache_read_tokens, cache_write_tokens, turns,
#         subagents, tool_calls, approvals, refused}, compaction's from its process's last result,
#         turns summed over its results, stranger-thread's cost, tokens,
#         turns and subagents summed over its first run and its rework, its
#         session the rework's, and per_path[] {path, passed, attempts, cost_usd, and the
#         same token fields summed over every attempt, failed ones included};
#         or {result: unavailable, reason}
#         The usage fields come from the claude JSON result: the four token
#         counts sum its `modelUsage` over every model (parent and child
#         agents), `turns` is `num_turns`, `subagents` is
#         `subagent_stats.spawned`. Claude's JSON carries no tool-call count or
#         auto-review, so there tool_calls, approvals and refused are null. On
#         codex the driver builds that JSON from the JSONL and the session's
#         rollout files (CODEX_HOME/sessions): one modelUsage entry per rollout,
#         tool_calls over the parent and subagents, approvals [{command,
#         outcome}] over every auto-review assessment, refused the commands of
#         those not allowed; no rollout found leaves them null. A field the result omits is null, never a guess; per_path is null for a field any attempt lacked.
#         Three repetitions per scenario are an engineering screen, not a
#         statistical comparison.
# exit:   0 pass · 1 a check failed · 2 unavailable, or a usage error, no jq or a Bash before 4.4,
#         which print on stderr only
set -uo pipefail

[ $# -eq 1 ] || { echo 'usage: scripts/live-run-ship.sh <ship-source>' >&2; exit 2; }
command -v jq >/dev/null || { echo 'jq not installed' >&2; exit 2; }
# The compaction path's coproc and {fd} redirections need Bash 4.1, and the
# lock's empty arrays under set -u need 4.4.
[ $(( BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] )) -ge 404 ] || { echo 'needs Bash 4.4 or later' >&2; exit 2; }
unavailable() { jq -cn --arg r "$1" '{result: "unavailable", reason: $r}'; exit 2; }
src=$(cd "$1" 2>/dev/null && pwd) || src=""
[ -f "$src/skills/ship-run/SKILL.md" ] || unavailable "not a ship source: $1 (no skills/ship-run/SKILL.md)"
runtime=${LIVE_RUN_RUNTIME:-claude}
case $runtime in
  claude) runtime_cmd='claude -p' skills_agent=claude-code ;;
  codex) runtime_cmd='codex exec' skills_agent=codex ;;
  *) unavailable "unknown runtime in LIVE_RUN_RUNTIME: $runtime" ;;
esac
for t in gh git npx "$runtime" timeout; do
  command -v "$t" >/dev/null || unavailable "$t not installed"
done
repo=${LIVE_RUN_REPO:-Gharib89/ship-fixture}
# Caps per claude run, set from the baseline of 4 happy-path runs: cost median
# $1.01, highest $1.25, so twice the highest; wall clock median 166 s, highest
# 189 s, under the 30 minutes the Verification allows. The defect path, from 4
# runs: cost $1.09 to $1.32, wall clock 195 to 220 s, so $2.65. The red path stops
# before a PR, from 3 runs: cost $0.26 to $0.31, wall clock 40 to 59 s, so $0.65.
# The no-issue path, from 5 runs on main (2026-12-04): cost $0.60 to $1.10, wall
# clock 118 to 220 s, so $2.20.
# A run costing past its path's cap is a failed check, not a reason to raise it.
# merge-policy, compaction and stranger-thread take the happy path's cap until
# runs of their own measure them; compaction's applies to its whole process,
# stranger-thread's to each of its two sessions.
budget_of() { case $1 in defect) echo 2.65 ;; red) echo 0.65 ;; no-issue) echo 2.20 ;; *) echo 2.50 ;; esac; }
wall_cap=${LIVE_RUN_WALL_S:-1800}
cut_turns=${LIVE_RUN_CUT_TURNS:-15}
paths=${LIVE_RUN_PATHS:-happy,ambiguous,defect,red,merge-policy,no-issue,head-moved,reviewer-outage,skipped-self-review}
for p in ${paths//,/ }; do
  case $p in happy|ambiguous|defect|red|merge-policy|compaction|stranger-thread|no-issue|head-moved|reviewer-outage|skipped-self-review) ;; *) unavailable "unknown path in LIVE_RUN_PATHS: $p" ;; esac
done
if [ "$runtime" = codex ]; then
  for p in ${paths//,/ }; do
    case $p in compaction|stranger-thread) unavailable "$p runs only on claude" ;; esac
  done
fi
stranger=${LIVE_RUN_STRANGER:-ahmed-gharib89}
stranger_token=""
case ",$paths," in
  *,stranger-thread,*) stranger_token=$(gh auth token -u "$stranger" 2>/dev/null) && [ -n "$stranger_token" ] \
    || unavailable "no gh token for the stranger account $stranger" ;;
esac
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# ship_body_closes: a PR closes the issue the way Ship reads it. This checkout's
# copy rather than <ship-source>'s, so a Ship under test cannot change how it is
# judged while this script runs from another checkout, as the profile's Run line
# runs it from the default branch; run from <ship-source>, the judge is its own.
# shellcheck source=../skills/ship-run/scripts/_lib.sh
source "$here/../skills/ship-run/scripts/_lib.sh"
# shellcheck source=live-run-ship.d/host.sh
source "$here/live-run-ship.d/host.sh"
# shellcheck source=live-run-ship.d/lock.sh
source "$here/live-run-ship.d/lock.sh"
tmp=$(mktemp -d)
# Armed before anything else can be interrupted; reset_host is a no-op until
# the issue exists, and lock_release until the lock is taken.
trap 'reset_host; lock_release; rm -rf "$tmp"' EXIT
trap 'exit 2' INT TERM
base=$tmp/fixture
issue=""
mark="" # set just before the issue create; see marked_issue
run_heads="" # head branches of the run's PRs, gathered as reset_host closes them

gh repo clone "$repo" "$base" -- -q || unavailable "cannot clone $repo"
[ "$(git -C "$base" rev-parse origin/main)" = "$(git -C "$base" rev-parse -q --verify 'seed^{commit}')" ] \
  || unavailable "$repo: main is not at its seed tag; reset it before a live run"

# Install ship, then each skill on ship's `composes` line that the seed lacks or
# holds at another ref, installed at its pin with the line preflight prints, so a
# pin move needs no re-seed. A reason left after the installs (one with no
# install line, or an install that missed its pin) would stop Ship at preflight,
# so it is unavailable here, before any paid run. The installs edit tracked files
# (skills-lock.json, the composed skills) and add untracked ones. Ship's in-place
# isolation refuses a dirty tree and its switch to origin/HEAD must not put the
# seed's versions back, so mark the edited tracked files skip-worktree and
# exclude the new untracked ones, locally: the tree reads clean, the switch
# keeps the files, and Ship's commits leave them out.
# The check reads the skill folder of the runtime the scenarios run on, not the
# one this script runs in.
(cd "$base" && npx -y skills@1.8.1 add "$src" --skill ship-run --agent "$skills_agent" -y) >"$tmp/install.log" 2>&1 \
  || { tail -n 40 "$tmp/install.log" >&2; unavailable "ship install from $src failed"; }
# Codex runs the repo's hooks from .codex/hooks.json, a tracked file of the
# source that the skills CLI does not install; excluded below like the installs.
if [ "$runtime" = codex ]; then
  [ -f "$src/.codex/hooks.json" ] || unavailable "$src has no .codex/hooks.json"
  mkdir -p "$base/.codex" && cp "$src/.codex/hooks.json" "$base/.codex/hooks.json" \
    || unavailable "cannot copy $src/.codex/hooks.json"
fi
composes=$(ship_frontmatter "$src/skills/ship-run/SKILL.md" composes)
while IFS= read -r reason; do
  case $reason in *'; run '*) ;; *) continue ;; esac
  read -ra cmd <<<"${reason##*; run }"
  # stdin from /dev/null: the reasons stream is the loop's, not the install's.
  (cd "$base" && "${cmd[@]}") </dev/null >"$tmp/install.log" 2>&1 \
    || { tail -n 40 "$tmp/install.log" >&2; unavailable "composed skill install failed: ${reason%%; run *}"; }
done < <(ship_missing_skill_reasons "$base" "$composes" "$skills_agent")
left=$(ship_missing_skill_reasons "$base" "$composes" "$skills_agent") \
  || unavailable "ship's skill check could not run on the fixture clone"
[ -z "$left" ] || unavailable "fixture clone fails ship's skill check: $(head -n 1 <<<"$left")"
git -C "$base" ls-files -m -z | (cd "$base" && xargs -0r git update-index --skip-worktree --)
# --untracked-files=normal: a status.showUntrackedFiles=no config would hide the
# new skill directories from both reads.
git -C "$base" status --porcelain --untracked-files=normal | sed -n 's/^?? //p' >> "$base/.git/info/exclude"
# Either write can fail (a locked index, a full disk), and Ship would then meet
# a dirty clone and refuse it as a check failure on a paid run.
dirty=$(git -C "$base" status --porcelain --untracked-files=normal) && [ -z "$dirty" ] \
  || unavailable "the fixture clone is not clean after the installs"
lock_take
sweep_host

# One Ship run of <path> on a new issue and a fresh copy of the fixture, judged,
# then reset. Appends its record to $tmp/runs; returns 0 pass, 1 fail.
attempt() { # <happy|ambiguous|defect|red|merge-policy|compaction|stranger-thread|no-issue> <attempt>
  local budget co=$tmp/$1-$2 failed=$tmp/failed-$1-$2 rc start wall pr="" flag="" reply run_file assignees prs mine branches state n b nums closing transcript="" ended=false ready
  budget=$(budget_of "$1")
  lock_refresh
  cp -a "$base" "$co" || unavailable "cannot copy the fixture clone"
  case $1 in
    happy) file_issue "$1" "$2" "$happy_title" "$happy_body" ;;
    ambiguous) file_issue "$1" "$2" "$ambiguous_title" "$ambiguous_body"; flag=--ambiguous ;;
    defect) file_issue "$1" "$2" "$defect_title" "$defect_body"; flag=--defect ;;
    red) file_issue "$1" "$2" "$red_title" "$red_body"; flag=--red ;;
    merge-policy|compaction|stranger-thread) file_issue "$1" "$2" "$happy_title" "$happy_body"; flag=--$1 ;;
    no-issue)
      ready=$(ready_issues) || unavailable "cannot list the ready issues on $repo"
      [ -z "$ready" ] || unavailable "an open unassigned ready-for-agent issue would be selected first: #$(head -n 1 <<<"$ready")"
      file_issue "$1" "$2" "$happy_title" "$happy_body"; flag=--$1 ;;
  esac

  start=$(date +%s)
  : > "$failed"
  : > "$co.start" # every Run file newer than this one is this attempt's
  case $1 in
    merge-policy) agent_run "$co" "$budget" "/ship-run $issue" ;;
    no-issue) agent_run "$co" "$budget" "/ship-run --unattended" ;;
    compaction) compaction_run "$co" "$budget" "$failed" ;;
    stranger-thread) stranger_run "$co" "$budget" "$failed" ;;
    *) agent_run "$co" "$budget" "/ship-run $issue --unattended" ;;
  esac
  rc=$?
  if [ -e "$co.ended" ]; then
    echo "cut: the run ended before turn $cut_turns" >> "$failed"
    ended=true
  elif [ "$1" = compaction ] && [ "$rc" -eq 0 ]; then
    transcript=$(find "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" -name "$(jq -r .session_id "$co.json").jsonl" 2>/dev/null | head -n 1)
  fi
  wall=$(( $(date +%s) - start ))
  if [ "$ended" = true ]; then
    :
  elif [ "$rc" -eq 124 ] || { [ "$rc" -eq 137 ] && [ "$wall" -ge "$wall_cap" ]; }; then
    echo "cap: wall clock $wall_cap s" >> "$failed"
  elif [ "$rc" -ne 0 ] && [ "$(subtype_of "$co.json")" = error_max_budget_usd ]; then
    echo "cap: budget \$$budget" >> "$failed"
  elif [ "$rc" -ne 0 ]; then
    # Any other nonzero exit is the runtime failing (auth, quota, API, a Codex turn.failed), not Ship stopping.
    tail -n 40 "$co.err" >&2; unavailable "$runtime_cmd failed"
  else
    # An exit 0 with no reply string (no output, cut short, not JSON) is a failed
    # read; an empty string is what Ship said, and the checks judge it.
    reply=$(jq -er '.result | strings' "$co.json" 2>/dev/null) \
      || { head -c 2000 "$co.json" >&2; tail -n 40 "$co.err" >&2; unavailable "$runtime_cmd output unreadable"; }
    # The Run file sits under XDG_STATE_HOME, which this script pointed into $tmp.
    run_file=$(run_file_of)
    assignees=$(gh api "repos/$repo/issues/$issue" --jq '[.assignees[].login]') || unavailable "cannot read issue #$issue"
    prs=$(open_prs) || unavailable "cannot list PRs"
    mine=$(run_prs "$prs") || unavailable "cannot read the open PRs"
    branches=$(run_branches) || unavailable "cannot read the branches"
    # The stranger-thread path adds the PR's head around its rework.
    jq -n --argjson a "$assignees" --argjson p "$prs" --arg b "$branches" \
      --arg r "$reply" --slurpfile x <(cat "$co.stranger.json" 2>/dev/null || echo '{}') \
      '{assignees: $a, open_prs: [$p[] | {number, body}], branches: ($b | split("\n") | map(select(. != ""))),
        reply: $r} + $x[0]' > "$co.host.json"
    pr=$(head -n 1 <<<"$mine" | cut -d ' ' -f 1)
    # The outline's files are read at the head of the one PR whose body closes
    # the issue, the body the checks judge, not in this repo or at seed.
    nums=$(closing_prs "$prs") || unavailable "cannot read the open PRs"
    read -ra closing <<<"$(tr '\n' ' ' <<<"$nums")"
    if [ "${#closing[@]}" -eq 1 ]; then
      { git -C "$co" fetch -q origin "pull/${closing[0]}/head" && git -C "$co" worktree add -q --detach "$co.head" FETCH_HEAD; } \
        >/dev/null 2>&1 || unavailable "cannot check out PR #${closing[0]}'s head"
    fi
    [ "$1" != no-issue ] || no_issue_state "$co" "${closing[@]}"
    TRANSCRIPT=$transcript PR_ROOT=${closing[0]:+$co.head} PR_TEMPLATE=$co/.github/pull_request_template.md \
      "$here/live-run-checks.sh" ${flag:+"$flag"} "${run_file:-$tmp/no-run-file}" "$co.host.json" "$issue" >> "$failed"
    [ $? -le 1 ] || unavailable "live-run-checks.sh failed as tooling"
  fi

  # Reset, then read the fixture back: a read that fails leaves cleanup unproven.
  reset_host
  if state=$(gh api "repos/$repo/issues/$issue" --jq .state) && prs=$(open_prs) && mine=$(run_prs "$prs") \
    && branches=$(run_branches); then
    { [ "$state" = closed ] || echo "cleanup: left issue #$issue open"
      while read -r n _; do [ -z "$n" ] || echo "cleanup: left PR #$n open"; done <<<"$mine"
      for b in $branches; do echo "cleanup: left branch $b"; done
    } >> "$failed"
  else
    echo "cleanup: unverified, a fixture read failed" >> "$failed"
  fi

  record "$1" "$2" "$failed" "$issue" "${pr:-null}" "$wall" "$co.json"
  issue="" mark="" run_heads=""
  [ ! -s "$failed" ]
}

# shellcheck source=live-run-ship.d/paths.sh
source "$here/live-run-ship.d/paths.sh"
# shellcheck source=live-run-ship.d/claude.sh
source "$here/live-run-ship.d/claude.sh"

for path in ${paths//,/ }; do
  case $path in
    head-moved|reviewer-outage|skipped-self-review) stub_attempt "$path" 1 || stub_attempt "$path" 2 ;;
    *) attempt "$path" 1 || attempt "$path" 2 ;;
  esac
done

out=$(fold_runs "$tmp/runs" "$runtime")
printf '%s\n' "$out"
[ "$(jq -r .result <<<"$out")" = pass ]
