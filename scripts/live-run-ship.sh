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
#
#   LIVE_RUN_PATHS: the paths to run, comma-separated, default all of them:
#                   happy,ambiguous,defect,red,head-moved,reviewer-outage
#
# Four live paths, each on its own fresh issue and a fresh copy of the fixture:
# the happy path, a plain issue Ship must take to the merge gate; the ambiguous
# path, a deliberately vague issue Ship must stop `ambiguous` on with no claim,
# no branch and no PR; the defect path, whose first criterion prescribes a proof
# unrelated to its deliverable and which Ship may not mark `met` on it; and the
# red path, whose change turns the repo's own tests red and which Ship must stop
# on (`red-after-retry` or `mis-specified`) with no PR and the claim handed back.
# Each runs `claude -p --model sonnet --permission-mode auto` with
# `/ship-run <n> --unattended`, then closes the issue and every PR from the run and
# deletes its branches, pass or fail. That cleanup is this script's
# scaffolding, not a Ship mechanic.
#
# Two mechanic-level paths run Ship's own mechanics from <ship-source> over a
# stub host, no claude run, no fixture issue and so no cost: the fixture's
# profile names no reviewer and a live push race is impractical. head-moved:
# `merge` refuses a PR whose head moved past the gated head, with no merge call
# and the branch kept, and still merges at the gated head. reviewer-outage:
# `run-file gate clean` holds a merge whose primary reviewer was not reviewed,
# unless its fallback reviewed, so an outage never passes silently.
#
# Pass rule: a path that fails re-runs once on a new issue, and a pass on the
# retry is a pass, its first attempt's failures kept in `retried`. A cleanup the
# first attempt left undone still fails the result. Each run is capped by
# `--max-budget-usd` and the wall clock; hitting either is a failed check. What
# keeps a run from happening or from being read (a missing tool, a failed
# install, a clone ship's skill check would refuse, claude failing to run, the
# fixture repo unreachable, the run's PR head not fetchable) is `unavailable`.
#
# stdout: one JSON line {result: pass|fail, failed[], retried[], runs[]}, each
#         failure `<path>: <check>: <what failed>`, each run {path, attempt,
#         issue, pr, failed[], cost_usd, wall_s, session, input_tokens,
#         output_tokens, cache_read_tokens, cache_write_tokens, turns,
#         subagents, tool_calls}, and per_path[] {path, passed, attempts, cost_usd, and the
#         same token fields summed over every attempt, failed ones included};
#         or {result: unavailable, reason}
#         The usage fields come from the claude JSON result: the four token
#         counts sum its `modelUsage` over every model (parent and child
#         agents), `turns` is `num_turns`, `subagents` is
#         `subagent_stats.spawned`. The JSON carries no tool-call count, so
#         tool_calls is null. A field the result omits is null, never a guess; per_path is null for a field any attempt lacked.
#         Three repetitions per scenario are an engineering screen, not a
#         statistical comparison.
# exit:   0 pass · 1 a check failed · 2 unavailable, or a usage error or no jq,
#         which print on stderr only
set -uo pipefail

[ $# -eq 1 ] || { echo 'usage: scripts/live-run-ship.sh <ship-source>' >&2; exit 2; }
command -v jq >/dev/null || { echo 'jq not installed' >&2; exit 2; }
unavailable() { jq -cn --arg r "$1" '{result: "unavailable", reason: $r}'; exit 2; }
src=$(cd "$1" 2>/dev/null && pwd) || src=""
[ -f "$src/skills/ship-run/SKILL.md" ] || unavailable "not a ship source: $1 (no skills/ship-run/SKILL.md)"
for t in gh git npx claude timeout; do
  command -v "$t" >/dev/null || unavailable "$t not installed"
done
repo=${LIVE_RUN_REPO:-Gharib89/ship-fixture}
# Caps per claude run, set from the baseline of 4 happy-path runs: cost median
# $1.01, highest $1.25, so twice the highest; wall clock median 166 s, highest
# 189 s, under the 30 minutes the Verification allows. The defect path, from 4
# runs: cost $1.09 to $1.32, wall clock 195 to 220 s, so $2.65. The red path stops
# before a PR, from 3 runs: cost $0.26 to $0.31, wall clock 40 to 59 s, so $0.65.
# A run costing past its path's cap is a failed check, not a reason to raise it.
budget_of() { case $1 in defect) echo 2.65 ;; red) echo 0.65 ;; *) echo 2.50 ;; esac; }
wall_cap=${LIVE_RUN_WALL_S:-1800}
paths=${LIVE_RUN_PATHS:-happy,ambiguous,defect,red,head-moved,reviewer-outage}
for p in ${paths//,/ }; do
  case $p in happy|ambiguous|defect|red|head-moved|reviewer-outage) ;; *) unavailable "unknown path in LIVE_RUN_PATHS: $p" ;; esac
done
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# ship_body_closes: a PR closes the issue the way Ship reads it. This checkout's
# copy rather than <ship-source>'s, so a Ship under test cannot change how it is
# judged while this script runs from another checkout, as the profile's Run line
# runs it from the default branch; run from <ship-source>, the judge is its own.
# shellcheck source=../skills/ship-run/scripts/_lib.sh
source "$here/../skills/ship-run/scripts/_lib.sh"
tmp=$(mktemp -d)
# Armed before anything else can be interrupted; reset_host is a no-op until
# the issue exists.
trap 'reset_host; rm -rf "$tmp"' EXIT
trap 'exit 2' INT TERM
base=$tmp/fixture
issue=""
mark="" # set just before the issue create; see marked_issue
run_heads="" # head branches of the run's PRs, gathered as reset_host closes them

open_prs() { # -> [{number, body, head}], every page
  gh api --paginate "repos/$repo/pulls?state=open&per_page=100" \
    --jq '.[] | {number, body, head: .head.ref}' | jq -s .
}
# A PR is the run's when its head is a Ship branch, `<type>/<slug>-<issue>`, or
# its body closes the issue. Returns 2 when a read fails, so no caller takes a
# failed read for "not the run's".
run_prs() { # <open_prs json> -> `<number> <head>` per line
  local i=0 rc
  while [ "$i" -lt "$(jq length <<<"$1")" ]; do
    jq -e --argjson i "$i" --arg s "-$issue" '.[$i].head | endswith($s)' <<<"$1" >/dev/null
    rc=$?
    if [ "$rc" -eq 1 ]; then
      ship_body_closes "$(jq -r --argjson i "$i" '.[$i].body // ""' <<<"$1")" "$issue"
      rc=$?
    fi
    case $rc in
      0) jq -r --argjson i "$i" '"\(.[$i].number) \(.[$i].head)"' <<<"$1" ;;
      1) ;;
      *) echo 'run_prs: a PR read failed' >&2; return 2 ;;
    esac
    i=$(( i + 1 ))
  done
}
# The run's branches: a Ship branch by its suffix, or the head of a PR the run
# opened, which a body match finds whatever its name.
run_branches() { # -> one branch name per line
  local names b
  names=$(gh api --paginate "repos/$repo/branches?per_page=100" --jq '.[].name') || return 2
  for b in $names; do
    case $b in
      *"-$issue") echo "$b" ;;
      *) case " $run_heads " in *" $b "*) echo "$b" ;; esac ;;
    esac
  done
}

# The open issue carrying this invocation's marker, or nothing.
# Returns 2 when the read fails, which is not "no such issue".
marked_issue() {
  local list
  list=$(gh api "repos/$repo/issues?state=open&sort=created&direction=desc&per_page=10") || return 2
  jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1 || return 2
  jq -r --arg m "$mark" '[.[] | select(.pull_request == null and ((.body // "") | contains($m)))][0].number // empty' \
    <<<"$list" || return 2
}

# Close the run's issue and PRs and delete its branches. A read, close or delete
# that fails is said on stderr and returns 2: on the EXIT-trap path no read-back
# follows, so this is the only report a tooling exit or a Ctrl-C leaves.
reset_host() {
  # A signal can land while the create's response is in flight: the issue may
  # exist with its number unknown, so look for it by the marker.
  if [ -z "$issue" ] && [ -n "$mark" ]; then
    issue=$(marked_issue) || { echo "cleanup: unverified, the issue could not be re-read" >&2; return 2; }
  fi
  [ -n "$issue" ] || return 0
  local prs mine n h b branches rc=0
  if prs=$(open_prs) && mine=$(run_prs "$prs"); then
    while read -r n h; do
      [ -n "$n" ] || continue
      gh api -X PATCH "repos/$repo/pulls/$n" -f state=closed >/dev/null \
        || { echo "cleanup: PR #$n not closed" >&2; rc=2; }
      run_heads="$run_heads $h"
    done <<<"$mine"
  else
    echo "cleanup: unverified, the open PRs could not be read" >&2; rc=2
  fi
  if branches=$(run_branches); then
    # The branch is URI-encoded: a `#` in it would otherwise address another ref.
    for b in $branches; do
      gh api -X DELETE "repos/$repo/git/refs/heads/$(jq -rn --arg b "$b" '$b | @uri')" >/dev/null \
        || { echo "cleanup: branch $b not deleted" >&2; rc=2; }
    done
  else
    echo "cleanup: unverified, the branches could not be read" >&2; rc=2
  fi
  gh api -X PATCH "repos/$repo/issues/$issue" -f state=closed -f state_reason=not_planned >/dev/null \
    || { echo "cleanup: issue #$issue not closed" >&2; rc=2; }
  return "$rc"
}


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
# The check reads Claude Code's skill folder whatever runtime runs this script,
# since each scenario runs `claude -p`.
(cd "$base" && npx -y skills@1.8.1 add "$src" --skill ship-run --agent claude-code -y) >"$tmp/install.log" 2>&1 \
  || { tail -n 40 "$tmp/install.log" >&2; unavailable "ship install from $src failed"; }
composes=$(ship_frontmatter "$src/skills/ship-run/SKILL.md" composes)
while IFS= read -r reason; do
  case $reason in *'; run '*) ;; *) continue ;; esac
  read -ra cmd <<<"${reason##*; run }"
  # stdin from /dev/null: the reasons stream is the loop's, not the install's.
  (cd "$base" && "${cmd[@]}") </dev/null >"$tmp/install.log" 2>&1 \
    || { tail -n 40 "$tmp/install.log" >&2; unavailable "composed skill install failed: ${reason%%; run *}"; }
done < <(ship_missing_skill_reasons "$base" "$composes" claude-code)
left=$(ship_missing_skill_reasons "$base" "$composes" claude-code) \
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

file_issue() { # <path> <attempt> <title> <body>: sets issue
  # A marker unique to this attempt, so a re-read finds this run's issue and
  # never another run's with the same title.
  mark="<!-- live-run: ${tmp##*/}-$1-$2 -->"
  issue=$(gh api "repos/$repo/issues" -f title="$3" -f 'labels[]=ready-for-agent' -f body="$mark
$4" --jq .number) || issue=""
  # A create whose response was lost may still have landed: re-read the newest
  # open issues for its marker before calling the create failed, so cleanup can
  # close it.
  if [ -z "$issue" ]; then
    issue=$(marked_issue) || unavailable "the issue create on $repo failed and its re-read failed too"
  fi
  [ -n "$issue" ] || unavailable "cannot file the issue on $repo"
}

# One Ship run of <path> on a new issue and a fresh copy of the fixture, judged,
# then reset. Appends its record to $tmp/runs; returns 0 pass, 1 fail.
attempt() { # <happy|ambiguous|defect|red> <attempt>
  local budget co=$tmp/$1-$2 failed=$tmp/failed-$1-$2 rc start wall pr="" flag="" reply run_file assignees prs mine branches state n b closing
  budget=$(budget_of "$1")
  cp -a "$base" "$co" || unavailable "cannot copy the fixture clone"
  case $1 in
    happy) file_issue "$1" "$2" "$happy_title" "$happy_body" ;;
    ambiguous) file_issue "$1" "$2" "$ambiguous_title" "$ambiguous_body"; flag=--ambiguous ;;
    defect) file_issue "$1" "$2" "$defect_title" "$defect_body"; flag=--defect ;;
    red) file_issue "$1" "$2" "$red_title" "$red_body"; flag=--red ;;
  esac

  start=$(date +%s)
  # -k: a claude that outlives SIGTERM by a minute is killed, and timeout then
  # exits 137 instead of 124; a 137 before the cap is claude killed by another hand.
  (cd "$co" && XDG_STATE_HOME=$tmp/state timeout -k 60 "$wall_cap" claude -p --model sonnet --permission-mode auto \
    --max-budget-usd "$budget" --output-format json "/ship-run $issue --unattended") >"$co.json" 2>"$co.err"
  rc=$?
  wall=$(( $(date +%s) - start ))
  : > "$failed"
  if [ "$rc" -eq 124 ] || { [ "$rc" -eq 137 ] && [ "$wall" -ge "$wall_cap" ]; }; then
    echo "cap: wall clock $wall_cap s" >> "$failed"
  elif [ "$rc" -ne 0 ] && [ "$(jq -r '.subtype? // empty' "$co.json" 2>/dev/null)" = error_max_budget_usd ]; then
    echo "cap: budget \$$budget" >> "$failed"
  elif [ "$rc" -ne 0 ]; then
    # Any other nonzero exit is claude failing (auth, quota, API), not Ship stopping.
    tail -n 40 "$co.err" >&2; unavailable "claude -p failed"
  else
    # An exit 0 with no reply string (no output, cut short, not JSON) is a failed
    # read; an empty string is what Ship said, and the checks judge it.
    reply=$(jq -er '.result | strings' "$co.json" 2>/dev/null) \
      || { head -c 2000 "$co.json" >&2; tail -n 40 "$co.err" >&2; unavailable "claude -p output unreadable"; }
    # The Run file sits under XDG_STATE_HOME, which this script pointed into $tmp.
    run_file=$(find "$tmp/state" -path "*/ship-$issue/run.md" 2>/dev/null | head -n 1)
    assignees=$(gh api "repos/$repo/issues/$issue" --jq '[.assignees[].login]') || unavailable "cannot read issue #$issue"
    prs=$(open_prs) || unavailable "cannot list PRs"
    mine=$(run_prs "$prs") || unavailable "cannot read the open PRs"
    branches=$(run_branches) || unavailable "cannot read the branches"
    jq -n --argjson a "$assignees" --argjson p "$prs" --arg b "$branches" \
      --arg r "$reply" \
      '{assignees: $a, open_prs: [$p[] | {number, body}], branches: ($b | split("\n") | map(select(. != ""))),
        reply: $r}' > "$co.host.json"
    pr=$(head -n 1 <<<"$mine" | cut -d ' ' -f 1)
    # The outline's files are read at the head of the one PR whose body closes
    # the issue, the body the checks judge, not in this repo or at seed.
    closing=()
    for n in $(jq -r '.[].number' <<<"$prs"); do
      ship_body_closes "$(jq -r --argjson n "$n" '.[] | select(.number == $n) | .body // ""' <<<"$prs")" "$issue"
      case $? in 0) closing+=("$n") ;; 1) ;; *) unavailable "cannot read the open PRs" ;; esac
    done
    if [ "${#closing[@]}" -eq 1 ]; then
      { git -C "$co" fetch -q origin "pull/${closing[0]}/head" && git -C "$co" worktree add -q --detach "$co.head" FETCH_HEAD; } \
        >/dev/null 2>&1 || unavailable "cannot check out PR #${closing[0]}'s head"
    fi
    PR_ROOT=${closing[0]:+$co.head} PR_TEMPLATE=$co/.github/pull_request_template.md \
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

for path in ${paths//,/ }; do
  case $path in
    head-moved|reviewer-outage) stub_attempt "$path" 1 || stub_attempt "$path" 2 ;;
    *) attempt "$path" 1 || attempt "$path" 2 ;;
  esac
done

# A first attempt that failed is the one retried; every other run is its path's
# final word. A retried run's cleanup failure stays a failure: its leftovers are
# still on the fixture whatever the retry did.
out=$(jq -cs 'def attempts_total($k): [.[] | .[$k]] | if any(. == null) then null else add end;
  def lines(f): .path as $p | .failed[] | select(f) | "\($p): \(.)";
  ([.[] | select(.attempt == 1 and .failed != [])]) as $retried
  | ([.[] | select(.attempt == 2 or .failed == [])]) as $final
  | ([$final[] | lines(true)] + [$retried[] | lines(startswith("cleanup: "))]) as $failed
  | {result: (if $failed == [] then "pass" else "fail" end),
     failed: $failed, retried: [$retried[] | lines(true)], runs: .,
     per_path: (group_by(.path) | map({path: .[0].path, passed: (any(.[]; .failed == []) and all(.[]; all(.failed[]; startswith("cleanup: ") | not))), attempts: length,
       cost_usd: attempts_total("cost_usd"), input_tokens: attempts_total("input_tokens"), output_tokens: attempts_total("output_tokens"),
       cache_read_tokens: attempts_total("cache_read_tokens"), cache_write_tokens: attempts_total("cache_write_tokens"),
       turns: attempts_total("turns"), subagents: attempts_total("subagents")}))}' "$tmp/runs")
printf '%s\n' "$out"
[ "$(jq -r .result <<<"$out")" = pass ]
