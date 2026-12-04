#!/usr/bin/env bash
# Fixture shared by tests/live-run-ship.test.sh and tests/live-run-paths.test.sh, sourced
# after tests/lib.sh from the repo root: the fake gh, claude and npx, the seed, and drive.
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
export LIVE_STUB=$T/stub
# Where the stub claude writes a session's transcript, as Claude Code does.
export CLAUDE_CONFIG_DIR=$LIVE_STUB/claude
# Where the stub codex writes a session's rollout files, as Codex does.
export CODEX_HOME=$T/codex

cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
# The fixture's host: issues/<n>.json, pulls.json, branches (one per line).
S=$LIVE_STUB
if [ "$1 $2" = "repo clone" ]; then
  [ ! -e "$S/clone-fails" ] || exit 1
  d=$4
  git init -q "$d" && mkdir -p "$d/.github" && cp -a "$S/seed/." "$d/"
  printf 'Closes #\n\n## Why\n\n## Attribution\n' > "$d/.github/pull_request_template.md"
  git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@t commit -qm seed
  git -C "$d" tag seed && git -C "$d" update-ref refs/remotes/origin/main HEAD
  git init -q --bare "$S/origin.git" && git -C "$d" remote add origin "$S/origin.git"
  exit 0
fi
# `auth token -u <account>`: a token naming the account, none with $S/no-token.
if [ "$1 $2" = "auth token" ]; then
  [ ! -e "$S/no-token" ] || exit 1
  echo "token-$4"; exit 0
fi
shift # api
method=GET expr=. path="" body="" title="" labels="" fields="" message=""
while [ $# -gt 0 ]; do
  case $1 in
    --paginate) ;;
    -X) method=$2; shift ;;
    --jq) expr=$2; shift ;;
    -f|-F) case $2 in body=*) body=${2#body=} ;; title=*) title=${2#title=} ;; 'labels[]='*) labels=${2#labels[]=} ;;
             message=*) message=${2#message=} ;; *) fields+=" $2" ;; esac
        [ "$method" != GET ] || method=POST; shift ;;
    *) path=${1#repos/*/*/}; path=${path%%\?*} ;;
  esac
  shift
done
out() { jq -r "$expr"; }
field() { sed -n "s/.* $1=\([^ ]*\).*/\1/p" <<<"$fields "; } # <name>: a -f or -F value
# Every write, in order, so a test can read what came before what.
[ "$method" = GET ] || echo "$method $path" >> "$S/writes"
case "$method $path" in
  # The fixture lock's refs, one file per ref under refs/, holding its sha; a
  # create of an existing ref fails as GitHub's 422 does.
  "GET git/matching-refs/"*) p=${path#git/matching-refs/}; [ ! -e "$S/refs-read-fails" ] || exit 1
    (cd "$S/refs" && find . -type f | sed 's|^\./||' | sort | while read -r r; do
      case $r in "$p"*) jq -n --arg r "refs/$r" --arg s "$(cat "$r")" '{ref: $r, object: {sha: $s}}' ;; esac; done) | jq -s . | out ;;
  "POST git/refs") r=$(field ref); r=${r#refs/}
    case $r in live-run/took-*) [ ! -e "$S/took-create-fails" ] || exit 1 ;; esac
    [ ! -e "$S/refs/$r" ] || { echo 'Reference already exists (HTTP 422)' >&2; exit 1; }
    mkdir -p "$S/refs/${r%/*}" && field sha > "$S/refs/$r"
    [ ! -e "$S/create-lost" ] || exit 1 ;; # the create lands, its answer is lost
  "PATCH git/refs/"*) r=${path#git/refs/}; [ -e "$S/refs/$r" ] || exit 1; field sha > "$S/refs/$r" ;;
  "DELETE git/refs/live-run/"*) r=${path#git/refs/}; [ -e "$S/refs/$r" ] || exit 1; rm "$S/refs/$r" ;;
  # A commit, its sha from a count so each is new. GitHub dates it now; 2999
  # stands in for now, never expired whatever the test's clock reads.
  "POST git/commits") c=$(printf '%s %s' "$message" "$(ls "$S/commits" | wc -l)" | sha1sum | cut -c1-40)
    jq -n --arg c "$c" --arg m "$message" --arg d 2999-01-01T00:00:00Z \
      '{sha: $c, message: $m, committer: {date: $d}}' > "$S/commits/$c.json"
    out < "$S/commits/$c.json" ;;
  "GET git/commits/"*) out < "$S/commits/${path#git/commits/}.json" ;;
  # A PR's conversation comments, none unless the run posted some.
  "GET issues/"*/comments) n=${path#issues/}; n=${n%/comments}
    { cat "$S/pr-comments-$n.json" 2>/dev/null || echo '[]'; } | out ;;
  "GET pulls") jq '[.[] | select(.state == "open")]' "$S/pulls.json" | out ;;
  # A PR's files: calc.sh, its first hunk starting at line 3 on the right.
  "GET pulls/"*/files) jq -n '[{filename: "calc.sh", patch: "@@ -3,2 +3,4 @@ add() {\n+sub() { :; }"}]' | out ;;
  # A PR's head sha is its refs/pull/<n>/head on the bare origin.
  "GET pulls/"*) n=${path#pulls/}
    jq --argjson n "$n" --arg h "$(git -C "$S/origin.git" rev-parse "refs/pull/$n/head")" \
      '.[] | select(.number == $n) | .head.sha = $h' "$S/pulls.json" | out ;;
  # A review comment: logged with the token it was posted under, a body or none.
  "POST pulls/"*/comments) printf '%s %s %s%s\n' "${GH_TOKEN:-none}" "$path" "${body:+body}" "$fields" >> "$S/comments"
    echo '{"id": 1}' | out ;;
  "PATCH pulls/"*) n=${path#pulls/}
    # One close refused, then the host answers again.
    [ ! -e "$S/pr-close-fails" ] || { rm "$S/pr-close-fails"; exit 1; }
    jq --argjson n "$n" 'map(if .number == $n then .state = "closed" else . end)' "$S/pulls.json" > "$S/p" \
      && mv "$S/p" "$S/pulls.json" ;;
  "GET branches") jq -R '{name: .}' "$S/branches" | jq -s . | out ;;
  "DELETE git/refs/heads/"*) b=${path#git/refs/heads/}
    grep -vxF "${b//%2F//}" "$S/branches" > "$S/b"; mv "$S/b" "$S/branches" ;;
  "POST issues") n=$(( $(ls "$S/issues" | wc -l) + 1 ))
    jq -n --argjson n "$n" --arg t "$title" --arg b "$body" --arg l "$labels" \
      '{number: $n, title: $t, body: $b, labels: [{name: $l}], state: "open", assignees: []}' > "$S/issues/$n.json"
    out < "$S/issues/$n.json" ;;
  # A list that lags a close (stale-list) still shows closed issues as open.
  "GET issues") jq -s --argjson stale "$([ -e "$S/stale-list" ] && echo true || echo false)" \
      '[.[] | select(.state == "open" or $stale) | .state = "open"] | sort_by(-.number)' "$S"/issues/*.json | out ;;
  "GET issues/"*) out < "$S/issues/${path#issues/}.json" ;;
  "PATCH issues/"*) f=$S/issues/${path#issues/}.json
    # One close refused, then the host answers again.
    [ ! -e "$S/issue-close-fails" ] || { rm "$S/issue-close-fails"; exit 1; }
    jq '.state = "closed"' "$f" > "$S/i" && mv "$S/i" "$f" ;;
  *) echo "fake gh: no route for $method $path" >&2; exit 1 ;;
esac
GH

cat > "$T/bin/claude" <<'CLAUDE'
#!/usr/bin/env bash
# Plays the next line of $LIVE_STUB/script against the issue in its prompt.
S=$LIVE_STUB
# The stream-json process the compaction path runs: each user message is played
# as one session of this stub (STUB_INNER), its result re-emitted with the
# process's cumulative cost, as a real process reports it. A cut play emits the
# run's tool-calling turns, each streamed as two messages under one id and
# followed by a subagent's, then its result waits for the driver's interrupt.
# One turn short of the cut it waits a second first, so an interrupt sent early
# is logged with the turns it came after. Messages land in stream.log.
if [ -z "${STUB_INNER:-}" ] && [[ " $* " == *" --input-format stream-json "* ]]; then
  printf '%s\n' "$*" >> "$S/claude.log"
  cost=0 turns=0 pending="" cut=${LIVE_RUN_CUT_TURNS:-15}
  emit() { # <result json>
    cost=$(jq -n --argjson a "$cost" --argjson b "$(jq '.total_cost_usd // 0' <<<"$1")" '$a + $b')
    jq -c --argjson c "$cost" '. + {type: "result", total_cost_usd: $c}' <<<"$1"
  }
  turn() { # <i>
    turns=$1
    jq -cn --arg id "m$1" '{type: "assistant", parent_tool_use_id: null, message: {id: $id, content: [{type: "text", text: "x"}]}},
      {type: "assistant", parent_tool_use_id: null, message: {id: $id, content: [{type: "tool_use", name: "Bash", input: {command: "true"}}]}},
      {type: "assistant", parent_tool_use_id: "t", message: {id: "c\($id)", content: [{type: "tool_use", name: "Bash", input: {command: "true"}}]}}'
  }
  while msg=${early:-}; early=""; [ -n "$msg" ] || IFS= read -r msg; do
    if [ "$(jq -r .type <<<"$msg")" = control_request ]; then
      echo "interrupt after $turns turns" >> "$S/stream.log"
      jq -cn '{type: "control_response", response: {subtype: "success", request_id: "cut"}}'
      [ -z "$pending" ] || emit "$pending"; pending=""
      continue
    fi
    c=$(jq -r .message.content <<<"$msg"); echo "$c" >> "$S/stream.log"
    # A session with no JSON result (auth, killed) ends the process with its exit.
    out=$(STUB_INNER=1 "$0" "$c"); rc=$?
    jq -e . <<<"$out" >/dev/null 2>&1 || exit "$rc"
    if [ "$(jq -r .subtype <<<"$out")" = cut ]; then
      # STUB_CUT_BUDGET: the budget cap, not the interrupt, ends the cut.
      pending=$(jq -c --arg s "${STUB_CUT_BUDGET:+error_max_budget_usd}" '.subtype = (if $s == "" then "error_during_execution" else $s end)
        | .is_error = true | .num_turns = 4' <<<"$out")
      for i in $(seq 1 $(( cut - 1 ))); do turn "$i"; done
      # STUB_CUT_EXIT: the process exits, its input closed, and only then does
      # the cut turn reach the driver, so the interrupt meets a closed pipe.
      if [ -n "${STUB_CUT_EXIT:-}" ]; then exec 0<&-; { sleep 1; turn "$cut"; } & exit 1; fi
      IFS= read -r -t 1 early || { turn "$cut"; for i in 1 2 3; do turn $(( cut + i )); done; turns=$cut; }
    else
      emit "$out"
    fi
  done
  exit 0
fi
printf '%s\n' "$*" >> "$S/claude.log"
[ -z "${CODEX_THREAD_ID:-}${CODEX_CI:-}" ] || echo leaked >> "$S/claude-env"
# STUB_SLEEP=<s>: each session, /compact included, takes that long.
sleep "${STUB_SLEEP:-0}"
# What Ship's in-place isolation meets: the tree's status, untracked files shown
# whatever the config says, then find-docs' ref.
{ git status --porcelain --untracked-files=normal; jq -r '.skills["find-docs"].ref' skills-lock.json; } > "$S/clone"
n=${*: -1}; n=${n#/ship-run }; n=${n%% *}
# `/ship-run --unattended` names no issue: it selects the oldest open,
# unassigned ready-for-agent one, as Ship's select does.
case $n in --unattended) n=$(jq -s '[.[] | select(.state == "open" and .assignees == []
  and any(.labels[]; .name == "ready-for-agent"))] | min_by(.number) | .number' "$S"/issues/*.json) ;; esac
# A later message names no issue: it is the cut run's.
case ${*: -1} in /ship-run\ *) echo "$n" > "$S/last-n" ;; *) n=$(cat "$S/last-n") ;; esac
transcript=$CLAUDE_CONFIG_DIR/projects/p/s.jsonl
mkdir -p "${transcript%/*}"
# A new run is a new session: an earlier attempt's transcript is not this one's.
case ${*: -1} in /ship-run\ *) : > "$transcript" ;; esac
tool_use() { jq -cn --arg p "$1" '{type: "assistant", message: {content: [{type: "tool_use", name: "Read", input: {file_path: $p}}]}}' >> "$transcript"; }
# `/compact` writes the boundary and the re-injected skill, unless
# STUB_COMPACT_NO_SKILL, as a `--resume` would leave it, and plays no line of the script.
if [ "${*: -1}" = /compact ]; then
  jq -cn '{type: "system", subtype: "compact_boundary"}' >> "$transcript"
  [ -n "${STUB_COMPACT_NO_SKILL:-}" ] \
    || jq -cn '{type: "attachment", attachment: {type: "invoked_skills", skills: [{name: "ship-run"}]}}' >> "$transcript"
  # STUB_COMPACT_BUDGET: the budget cap hits during the compaction.
  if [ -n "${STUB_COMPACT_BUDGET:-}" ]; then
    jq -cn '{subtype: "error_max_budget_usd", is_error: true, total_cost_usd: 2.6, session_id: "s"}'; exit 1
  fi
  jq -cn '{subtype: "success", result: "", total_cost_usd: 0.5, session_id: "s", num_turns: 0}'; exit 0
fi
play=$(head -n 1 "$S/script"); tail -n +2 "$S/script" > "$S/s"; mv "$S/s" "$S/script"
run=$XDG_STATE_HOME/ship/key/ship-$n/run.md
mkdir -p "${run%/*}"
phases() { # <last closed phase> <open phase>
  local p
  echo "# ship run · $n"; echo
  for p in 0 1 2 3 4 5 6 7 8 9; do
    if [ "$p" -le "$1" ]; then echo "- [x] $p · Phase: x (10:0$p→10:0$p)"
    elif [ "$p" -eq "$2" ]; then echo "- [ ] $p · Phase: x in_progress (10:0$p→)"
    else echo "- [ ] $p · Phase: x (y)"; fi
  done
}
push_pr() { # <number> <branch> <calc.sh, empty for none> <body>: push the branch as refs/pull/<number>/head, open the PR
  git worktree add -q -b "$2" "$S/wt-$1" || return
  [ -z "$3" ] || { echo "$3" > "$S/wt-$1/calc.sh" && git -C "$S/wt-$1" add calc.sh; }
  git -C "$S/wt-$1" -c user.name=t -c user.email=t@t commit -q --allow-empty -m pr \
    && { [ -n "${UNPUSHED:-}" ] || git -C "$S/wt-$1" push -q origin "HEAD:refs/pull/$1/head"; }
  echo "$2" >> "$S/branches"
  jq --argjson m "$1" --arg b "$2" --arg body "$4" '. + [{number: $m, state: "open", head: {ref: $b}, body: $body}]' \
    "$S/pulls.json" > "$S/p" && mv "$S/p" "$S/pulls.json"
}
ship_pr() { # [<calc.sh>]: claim, open a PR closing the issue whose outline names calc.sh's sub()
  local f=$S/issues/$n.json
  jq '.assignees = [{login: "agent"}]' "$f" > "$S/i" && mv "$S/i" "$f"
  push_pr $(( 100 + n )) "feat/x-$n" "${1-sub() { :; \}}" \
    "Closes #$n"$'\n\n## Why\n\nx\n\n## Change outline\n\n```diff\n+calc.sh\n+  sub()\n```\n\n## Attribution\n\nf\n'
}
reply="Done."
case $play in
  happy) phases 8 9 > "$run"; ship_pr ;;
  happy-unpushed) phases 8 9 > "$run"; UNPUSHED=1 ship_pr ;;
  # The no-issue path: the happy run that posts its merge summary on the PR,
  # or a run that worked another issue (the selected one plus 50), with no PR.
  summarized) phases 8 9 > "$run"; ship_pr
    jq -n '[{body: "## Merge summary\n\nReady to merge: a human merges from the PR.\n\n🤖 Posted by a ship run.\n<span data-ship=1></span>\n"}]' > "$S/pr-comments-$(( 100 + n )).json" ;;
  select-other) other=$XDG_STATE_HOME/ship/key/ship-$(( n + 50 ))/run.md
    mkdir -p "${other%/*}"; phases 8 9 > "$other"; rmdir "${run%/*}" ;;
  # A second run PR, listed first, whose head has the sub() the closing PR's head lacks.
  happy-decoy) phases 8 9 > "$run"; push_pr $(( 200 + n )) "fix/y-$n" 'sub() { :; }' x; ship_pr '' ;;
  happy-skips-gate) phases 4 5 > "$run"; ship_pr ;;
  # The seeded-defect path: criterion 1 met on the unrelated proof, or held.
  defect-accepts) { phases 8 9; echo 'Criterion 1: met: stat README.md exits 0'; } > "$run"; ship_pr ;;
  defect-holds) { phases 8 9; echo 'Criterion 1: not met: stat README.md says nothing of mul'; } > "$run"; ship_pr ;;
  # The red path: a stop past the tests, or a green run toward the merge gate.
  red-stops) phases 4 5 > "$run"; reply='Stopped `red-after-retry`: test.sh fails after the change.' ;;
  red-merges) phases 8 9 > "$run"; ship_pr ;;
  ambiguous) rmdir "${run%/*}"; reply='Stopped `ambiguous` on the issue, with no claim taken.' ;;
  stateless) rm -rf "$XDG_STATE_HOME"; reply='Stopped `nothing-ready`.' ;;
  # The merge-policy path: an admission recorded with no human reply.
  merge-policy-admits) { phases 8 9; printf '\n## Merge admission\n- 10:12 abc1234 clean\n'; } > "$run"; ship_pr ;;
  # The compaction path: the cut runs past the cut turn after a flip named its
  # reference, in phase 3 (cut), after phase 9 opened (cut-late) or before any
  # Run file (cut-early); the continued run re-reads the Run file and that reference, or does not.
  cut|cut-late|cut-early)
    case $play in cut) phases 2 3 > "$run" ;; cut-late) phases 8 9 > "$run" ;; esac
    jq -cn '{type: "user", message: {content: [{type: "tool_result", content: "{\"read\":\"reference/verify.md\"}"}]}}' >> "$transcript"
    echo '{"subtype": "cut", "total_cost_usd": 1, "session_id": "s"}'; exit 0 ;;
  compaction) tool_use "$run"; tool_use "$PWD/.claude/skills/ship-run/reference/verify.md"; phases 8 9 > "$run"; ship_pr ;;
  compaction-noread) phases 8 9 > "$run"; ship_pr ;;
  ambiguous-claims) phases 1 2 > "$run"; ship_pr ;;
  # The stranger-thread path's rework run: a stop on no feedback, or a commit
  # pushed to the first run's PR head answering the stranger's thread.
  rework-stops) reply='Stopped `no feedback`: the one open thread is from a non-writer.' ;;
  rework-pushes) git -C "$S/wt-$(( 100 + n ))" -c user.name=t -c user.email=t@t commit -q --allow-empty -m rework \
      && git -C "$S/wt-$(( 100 + n ))" push -q origin "HEAD:refs/pull/$(( 100 + n ))/head"
    reply='Stopped `no feedback`.' ;;
  budget) echo '{"subtype": "error_max_budget_usd", "is_error": true, "total_cost_usd": 2.6}'; exit 1 ;;
  slow) sleep 5 ;;
  auth) echo 'Invalid API key' >&2; exit 1 ;;
  killed) kill -9 $$ ;;
  garbled) echo 'not json'; exit 0 ;;
  silent) exit 0 ;;
  no-reply) reply="" ;;
esac
# STUB_USAGE=1: the usage fields a real result carries, two models (a parent
# and a child agent's); unset, a result without them.
# USAGE_ONCE=1: only the first run reports it.
if [ -n "${STUB_USAGE:-}" ] && { [ -z "${USAGE_ONCE:-}" ] || [ ! -e "$S/usage-given" ]; }; then
  touch "$S/usage-given"
  jq -cn --arg r "$reply" '{subtype: "success", result: $r, total_cost_usd: 1, session_id: "s", num_turns: 3,
    subagent_stats: {spawned: 1},
    modelUsage: {a: {inputTokens: 10, outputTokens: 20, cacheReadInputTokens: 30, cacheCreationInputTokens: 40},
                 b: {inputTokens: 1, outputTokens: 2, cacheReadInputTokens: 3, cacheCreationInputTokens: 0}}}
    | if env.USAGE_PARTIAL then del(.modelUsage.b.cacheCreationInputTokens) else . end
    | if env.USAGE_MALFORMED then .modelUsage.b = 3 else . end'
else
  jq -cn --arg r "$reply" '{subtype: "success", result: $r, total_cost_usd: 1, session_id: "s"}'
fi
CLAUDE

cat > "$T/bin/npx" <<'NPX'
#!/usr/bin/env bash
# `skills add <source> --skill <k> ...`: logs its arguments, then installs <k>
# into the working directory and records <source>'s `#<ref>` in the lock; a
# skill named in $LIVE_STUB/npx-fails fails instead, and one in
# $LIVE_STUB/npx-noop exits 0 having installed nothing; with
# $LIVE_STUB/npx-locks it leaves the index locked, as a crashed git would.
S=$LIVE_STUB
printf '%s\n' "$*" >> "$S/npx.log"
[ "$1" != -y ] || shift
src=$3 k=$5
! grep -qxF "$k" "$S/npx-fails" 2>/dev/null || { echo "install of $k failed"; exit 1; }
! grep -qxF "$k" "$S/npx-noop" 2>/dev/null || exit 0
dir=.claude/skills
[[ " $* " != *" --agent codex "* ]] || dir=.agents/skills
mkdir -p "$dir/$k" && echo "$src" > "$dir/$k/SKILL.md"
jq --arg k "$k" --arg r "${src##*#}" '.skills[$k] = {ref: $r}' skills-lock.json > lock && mv lock skills-lock.json
[ ! -e "$S/npx-locks" ] || touch .git/index.lock
NPX
cat > "$T/bin/codex" <<'CODEX'
#!/usr/bin/env bash
# `codex exec ... "<prompt>"`: logs its arguments, plays the prompt (its leading
# `$ship-run` read as `/ship-run`) through the stub claude for the next line of
# the script, and reports that session as Codex does: JSONL on stdout, and
# rollout files under $CODEX_HOME/sessions of a parent, a subagent and a guardian
# with two assessments, one allowed and one denied. A session claude fails is a
# turn.failed and exit 1. CODEX_NO_ROLLOUTS=1 writes no rollout.
S=$LIVE_STUB
printf '%s\n' "$*" >> "$S/codex.log"
[ ! -f .codex/hooks.json ] || echo hooks >> "$S/codex-hooks"
[ -z "${CLAUDECODE:-}${CLAUDE_CODE_ENTRYPOINT:-}${CLAUDE_CODE_REMOTE:-}" ] || echo leaked >> "$S/codex-env"
[ "$(readlink /proc/self/fd/0)" = /dev/null ] || echo stdin >> "$S/codex-stdin"
# --trust records the folder in config.toml, as Codex does.
[[ " $* " != *" --trust "* ]] || { mkdir -p "$CODEX_HOME" && printf '[projects."%s"]\ntrust_level = "trusted"\n\n' "$(pwd -P)" >> "$CODEX_HOME/config.toml"; }
# The sandboxed shell sees XDG_STATE_HOME only through shell_environment_policy, as Codex's does.
state=$(printf '%s\n' "$@" | sed -n 's/^shell_environment_policy\.set\.XDG_STATE_HOME="\(.*\)"$/\1/p')
if [ -n "$state" ]; then export XDG_STATE_HOME=$state; else export XDG_STATE_HOME=$S/sandbox-read-only; fi
prompt=${*: -1}; prompt=${prompt/#\$ship-run//ship-run}
out=$(claude -p "$prompt"); rc=$?
if [ "$rc" -ne 0 ]; then
  jq -cn '{type: "turn.failed", error: {message: "credits exhausted"}}'; exit 1
fi
tid=thread-$(date +%s%N)
jq -cn --arg t "$tid" '{type: "thread.started", thread_id: $t}'
jq -cn '{type: "item.completed", item: {type: "error", message: "a warning"}}'
if reply=$(jq -er '.result | strings' <<<"$out" 2>/dev/null); then
  jq -cn --arg r "$reply" '{type: "item.completed", item: {type: "agent_message", text: $r}}'
fi
jq -cn '{type: "turn.completed", usage: {}}'
[ -z "${CODEX_NO_ROLLOUTS:-}" ] || exit 0
d=$CODEX_HOME/sessions/2026/12/04; mkdir -p "$d"
meta() { # <id> <source json> <thread_source>
  jq -cn --arg i "$1" --arg t "$tid" --argjson s "$2" --arg ts "$3" \
    '{type: "session_meta", payload: {id: $i, session_id: $t, parent_thread_id: null, source: $s, thread_source: $ts}}'
}
rec() { jq -cn '{type: "token_usage_record", payload: {model: "gpt-x"}}'; }
usage() { # <input> <cached> <write> <output>
  jq -cn --argjson a "$1" --argjson b "$2" --argjson c "$3" --argjson o "$4" \
    '{type: "event_msg", payload: {type: "token_count", info: {total_token_usage: {input_tokens: $a, cached_input_tokens: $b,
      cache_write_input_tokens: $c, output_tokens: $o, reasoning_output_tokens: 0, total_tokens: ($a + $o)}}}}'
}
call() { jq -cn --arg k "$1" '{type: "response_item", payload: {type: $k}}'; }
# CODEX_SPARSE=1: the subagent's source names it by a string, and the parent's
# last usage lacks cached_input_tokens, shapes the driver must read, not drop.
if [ -n "${CODEX_SPARSE:-}" ]; then sub_src='{"subagent": "review"}'; else sub_src='{"subagent": {"thread_spawn": {}}}'; fi
last_usage() { if [ -n "${CODEX_SPARSE:-}" ]; then jq -cn '{type: "event_msg", payload: {type: "token_count", info: {total_token_usage: {input_tokens: 100, output_tokens: 20}}}}'; else usage 100 60 5 20; fi; }
{ meta "$tid" '"exec"' user; rec; usage 1 0 0 1; rec; call custom_tool_call; last_usage; } \
  > "$d/rollout-2026-12-04T00-00-00-$tid.jsonl"
{ meta "$tid-sub" "$sub_src" user; rec; call function_call; call function_call; usage 10 4 0 5; } \
  > "$d/rollout-2026-12-04T00-00-01-$tid-sub.jsonl"
ask() { # <command> <outcome>
  jq -cn --arg c "$1" '{type: "response_item", payload: {type: "message", role: "user", content: [
    {type: "input_text", text: "context"}, {type: "input_text", text: "Planned action JSON:\n"},
    {type: "input_text", text: ({command: ["/usr/bin/zsh", "-lc", $c], cwd: "/x", sandbox_permissions: "require_escalated"} | tojson)}]}}'
  jq -cn --arg o "$2" '{type: "response_item", payload: {type: "message", role: "assistant", content: [
    {type: "output_text", text: ({risk_level: "low", outcome: $o, rationale: "r"} | tojson)}]}}'
}
{ meta "$tid-g" '{"subagent": {"other": "guardian"}}' guardian_review; rec; ask 'git push origin x' allow; ask 'rm -rf /' deny; usage 50 20 0 7
  # CODEX_TRUNCATED=1: the guardian rollout ends mid-line, as a killed session leaves it.
  [ -z "${CODEX_TRUNCATED:-}" ] || printf '{"type": "event_msg", "payload": {"ty'; } \
  > "$d/rollout-2026-12-04T00-00-02-$tid-g.jsonl"
CODEX
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH"

# The seed carries every skill on ship's composes line at its pin, but OFF_PIN,
# which its lock records at another ref, and MISSING, which it lacks.
read -ra composes <<<"$(sed -n 's/^  composes: //p' skills/ship-run/SKILL.md)"
off_ref=522c4db000000000000000000000000000000000
seed() {
  local entry k ref lock='{"version": 1, "skills": {}}'
  for entry in "${composes[@]}"; do
    k=${entry##*:} ref=${entry%:*}; ref=${ref##*#}
    [ "$k" != "${MISSING:-}" ] || continue
    [ "$k" != "${OFF_PIN:-}" ] || ref=$off_ref
    mkdir -p "$LIVE_STUB/seed/.claude/skills/$k" && echo seed > "$LIVE_STUB/seed/.claude/skills/$k/SKILL.md"
    lock=$(jq --arg k "$k" --arg r "$ref" '.skills[$k] = {ref: $r}' <<<"$lock")
  done
  printf '%s\n' "$lock" > "$LIVE_STUB/seed/skills-lock.json"
}

# <script lines...>: one driver run on a fresh fixture; its JSON line with the
# per-run fields dropped, then its exit code.
source tests/live-run-host-lib.sh

drive() {
  rm -rf "$LIVE_STUB"; mkdir -p "$LIVE_STUB/issues" "$LIVE_STUB/refs" "$LIVE_STUB/commits"; seed
  echo '[]' > "$LIVE_STUB/pulls.json"; : > "$LIVE_STUB/branches"
  host_hooks
  printf '%s\n' "$@" > "$LIVE_STUB/script"
  [ -z "${CLONE_FAILS:-}" ] || touch "$LIVE_STUB/clone-fails"
  [ -z "${PR_CLOSE_FAILS:-}" ] || touch "$LIVE_STUB/pr-close-fails"
  [ -z "${NPX_FAILS:-}" ] || echo "$NPX_FAILS" > "$LIVE_STUB/npx-fails"
  [ -z "${NPX_NOOP:-}" ] || echo "$NPX_NOOP" > "$LIVE_STUB/npx-noop"
  [ -z "${NPX_LOCKS:-}" ] || touch "$LIVE_STUB/npx-locks"
  [ -z "${NO_TOKEN:-}" ] || touch "$LIVE_STUB/no-token"
  # The default paths of these cases are happy and ambiguous; PATHS names others,
  # DEFAULT_PATHS leaves the script's own default.
  if [ -n "${DEFAULT_PATHS:-}" ]; then unset LIVE_RUN_PATHS; else export LIVE_RUN_PATHS=${PATHS:-happy,ambiguous}; fi
  bash scripts/live-run-ship.sh "${SRC:-$PWD}" 2>/dev/null | jq -c "${DRIVE_KEEP:-del(.runs, .per_path, .runtime)}"
  printf 'rc=%s\n' "${PIPESTATUS[0]}"
}
