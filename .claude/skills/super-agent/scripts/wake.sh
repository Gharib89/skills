#!/usr/bin/env bash
# The wake command: one call carries out a routine wake, and the model judges only
# what is left. In order:
#
# 1. `reconcile`, with the flags it is given, as on any wake.
# 2. Each `cleanup` row on this machine (no `environment_id`) whose thread is at rest
#    (`t3 thread show`: neither running nor waiting, `sa_jq_active`'s `running`): its
#    worktree removed (`worktree.sh remove`, which keeps a dirty or unpushed one with its
#    reason; a task holding none has nothing to remove), then `ledger set <key>
#    cleanup_owed false`. The row moves to `settle`, since
#    settling the thread and the threads it started is a T3 call only the model has
#    (`t3 thread list` lists no helper threads, measured). A refusal (exit 1) is an
#    `escalate` row, reason `cleanup`. A remote row, one whose thread runs or cannot be
#    read, and one with an open need on its key stay `cleanup` rows for the model.
# 3. With `--fleet`, `--quota`, `--machine` and an own thread (`ledger self`, else
#    `$T3CODE_THREAD_ID`), each `ready` ticket row with no open need on its key. Before
#    the first, `quota.sh --save <--quota file> --wake wake-<epoch>` refreshes the
#    read (a failed read leaves the saved one; `SA_WAKE_ID` pins the id for a test, and
#    a saved read that already carries it stands). Then `launch.sh <key> --thread <own
#    thread>` with the row's areas (`ledger wait --area`), or `--whole-repo` with none,
#    and on a launch placed on
#    this machine `t3 thread start` in the repo's T3 project (read with
#    `t3 thread show` from an earlier local entry of the same repo), then `launch.sh
#    record`, for a worktree launch once `t3 thread show` lists the worktree T3 creates
#    after start returns (polled each second up to `SA_WORKTREE_WAIT`, default 10 s,
#    a whole number below 10000 or exit 2;
#    still missing, record refuses: `record-failed`). A `waiting` answer is silent;
#    any other refusal is an `escalate` row, its
#    reason the need word for launch's reason (`no-owner-skill`, `no-instance`,
#    `stale-ship`, else `launch`), its `detail.launch` launch's reason and
#    `detail.detail` launch's detail. A launch that names no reason (no JSON line, or
#    only an `error`) reads as `error`, `detail.error` its error, else its stderr's
#    last lines. No project is `no-project`, before
#    launch runs. A remote placement, and a start that fails, are undone (the entry
#    dropped, the waiting row put back as it was) and escalate as `launch`, its detail
#    naming what happened. Task rows stay `ready` for the model: a scratch task has no
#    project for `t3 thread start`.
# 4. The watcher, when one is owed (`watch.sh --owed`) and none runs: `watch.sh` started
#    as a transient `systemd-run --user` unit with `--wake <own thread>`, so its exit
#    sends the wake line to this thread. A unit, since T3 stops the thread's scope
#    when it parks the session, killing a `setsid` child with it (measured 2026-12-08).
#    The unit gets the user manager's environment, plus the variables the watcher
#    reads forwarded with `-E`; its stdout and stderr
#    are appended to `<ledger>.watch.log`. The command waits up to 5 s for it to hold
#    the lock.
# 5. The answer: one JSON line, then the text to post. After a launch the ledger's
#    status record is put back as it was before step 1 and `status` runs once more, so
#    the one block names everything this wake changed; otherwise the text is
#    reconcile's.
#
#   wake --ledger <file> [--fleet <file>] [--quota <file>] [--machine <key>] [--instance <id>]
#        [--reads <dir>] [--stall-window <s>] [--wait-window <s>]
#
# stdout: one JSON line {watcher, acted, changed, end_turn, summary, skill}, then the text
#         section, the whole chat message: `wake_text` (lib/posture.sh) of the status
#         answer, the away line, the status block or the no-change line.
#         `watcher` {running, pid, owed}; `acted` {removed, launched}, the keys whose
#         worktree went and {key, thread} per launch; `summary` reconcile's answer with
#         the rows done taken out (a finished `cleanup` row as a `settle` row {key, thread,
#         kind, outcome}, plus `kept`, worktree.sh's reason, when it kept the worktree;
#         a launched or tried `ready` row gone) and the wake's `escalate` rows added,
#         null when nothing is left to judge; `changed` whether it holds a row or an owed
#         action (`changed` in lib/changed.sh, a stage move and the status block
#         left out: the text carries those); `end_turn` the watcher running and nothing
#         changed; `skill` reconcile's `skill`.
# exit: 0 an answer · 2 usage, or reconcile's own exit 2 (its answer is printed)
set -uo pipefail
here=$(dirname "${BASH_SOURCE[0]}")
source "$here/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$here/lib/posture.sh" || sa_tooling "cannot source lib/posture.sh"

usage='usage: wake --ledger <file> [--fleet <file>] [--quota <file>] [--machine <key>] [--instance <id>] [--reads <dir>] [--stall-window <s>] [--wait-window <s>]'
sa_help "$usage" "$@"
ledger='' fleet='' quota='' machine='' pass=() wpass=() spass=()
while [ $# -gt 0 ]; do
  sa_flag_value "$usage" "${2:-}"
  case $1 in
    --ledger) ledger=$2 ;;
    --machine) machine=$2; shift 2; continue ;;
    --fleet) fleet=$2; wpass+=("$1" "$2"); spass+=("$1" "$2") ;;
    --quota) quota=$2; wpass+=("$1" "$2"); spass+=("$1" "$2") ;;
    --instance) wpass+=("$1" "$2"); spass+=("$1" "$2") ;;
    --reads) ;;
    --stall-window|--wait-window) sa_window_flag "$usage" "$2"; wpass+=("$1" "$2") ;;
    *) sa_tooling "$usage" ;;
  esac
  pass+=("$1" "$2"); shift 2
done
[ -n "$ledger" ] || sa_tooling "$usage"
# at most 4 digits, so `-ge` never meets a number too large for bash and errors into a hang
case ${SA_WORKTREE_WAIT:-10} in ''|*[!0-9]*|?????*) sa_tooling "SA_WORKTREE_WAIT must be a whole number of seconds below 10000" ;; esac

own=$(jq -r '.own_thread // empty' "$ledger" 2>/dev/null); own=${own:-${T3CODE_THREAD_ID:-}}

# start_watcher: the watcher running when one is owed, as {running, pid, owed} in $watcher
start_watcher() {
  local owed pid running=false n=0
  owed=$(bash "$here/watch.sh" --ledger "$ledger" --owed 2>/dev/null | jq -r '.owed // empty' 2>/dev/null)
  pid=$(cat "$ledger.watch" 2>/dev/null)
  if [ "$owed" = watcher ]; then
    local log=$ledger.watch.log envs=() v
    [ "${log#/}" != "$log" ] || log=$PWD/$log
    for v in PATH XDG_CONFIG_HOME XDG_STATE_HOME CLAUDE_CONFIG_DIR T3CODE_HOME T3CODE_THREAD_ID GH_TOKEN GH_CONFIG_DIR; do [ -z "${!v:-}" ] || envs+=(-E "$v"); done
    systemd-run --user -q --collect --same-dir -p "StandardOutput=append:$log" -p "StandardError=append:$log" ${envs[@]+"${envs[@]}"} \
      bash "$here/watch.sh" --ledger "$ledger" ${wpass[@]+"${wpass[@]}"} ${own:+--wake "$own"} </dev/null >>"$log" 2>&1
    while [ "$n" -lt 50 ]; do
      pid=$(cat "$ledger.watch" 2>/dev/null)
      [ -n "$pid" ] && sa_pid_runs "$pid" '*watch.sh*' && break
      sleep 0.1; n=$((n + 1))
    done
  fi
  [ -n "$pid" ] && sa_pid_runs "$pid" '*watch.sh*' && running=true
  watcher=$(jq -cn --argjson r "$running" --arg p "$pid" --arg o "$owed" \
    '{running: $r, pid: (if $r then ($p | tonumber) else null end), owed: (if $o == "" then null else $o end)}')
}

before=$(jq -c '.status // null' "$ledger" 2>/dev/null) || before=null
answer=$(bash "$here/reconcile.sh" "${pass[@]}"); rc=$?
if [ "$rc" -ne 0 ]; then start_watcher; printf '%s\n' "$answer"; exit "$rc"; fi
sa_answer "$answer"

# needed <key>: the ledger holds an open need on the key
needed() {
  jq -e --arg k "$1" "$sa_jq_norm"'any((.needs // [])[]; (.key | norm_repo) == ($k | norm_repo))' "$ledger" >/dev/null 2>&1
}
esc='[]' settle='[]' done_keys='[]' removed='[]' launched='[]' tried='[]'
# escalate <key> <reason> <detail>: an escalate row; a detail that is not one JSON value is kept as its text
escalate() {
  local d
  d=$(jq -cn --argjson d "$3" '$d' 2>/dev/null) || d=$(jq -cn --arg e "$3" '{error: $e}')
  esc=$(jq -c --arg k "$1" --arg r "$2" --argjson d "$d" '. + [{key: $k, thread: null, reason: $r, detail: $d}]' <<<"$esc")
}

# 2. cleanup
while IFS= read -r row; do
  key=$(jq -r .key <<<"$row") thread=$(jq -r '.thread // empty' <<<"$row") wt=$(jq -r '.worktree // empty' <<<"$row")
  needed "$key" && continue
  if [ -n "$thread" ]; then
    th=$(sa_thread_json "$thread") || continue
    [ "$(jq -r "$sa_jq_active"'running' <<<"$th")" = true ] && continue
  fi
  kept=''
  if [ -n "$wt" ]; then
    out=$(bash "$here/worktree.sh" remove --ledger "$ledger" "$key" 2>/dev/null); wrc=$?
    if [ "$wrc" -eq 1 ]; then
      escalate "$key" cleanup "$out"
      esc=$(jq -c --arg t "$thread" '.[-1].thread = (if $t == "" then null else $t end)' <<<"$esc")
      continue
    fi
    [ "$wrc" -eq 0 ] || continue
    [ "$(jq -r .removed <<<"$out")" != true ] || removed=$(jq -c --arg k "$key" '. + [$k]' <<<"$removed")
    kept=$(jq -r 'if .kept == true then .reason else empty end' <<<"$out")
  fi
  bash "$here/ledger.sh" --ledger "$ledger" set "$key" cleanup_owed false >/dev/null || continue
  done_keys=$(jq -c --arg k "$key" '. + [$k]' <<<"$done_keys")
  settle=$(jq -c --argjson r "$row" --arg kp "$kept" '. + [$r | {key, thread, kind, outcome} + (if $kp == "" then {} else {kept: $kp} end)]' <<<"$settle")
done < <(jq -c '.cleanup[]? | select(.environment_id == null)' <<<"$summary")

# project_of <repo>: the repo's T3 project id, from the newest local entry of that repo whose thread answers
project_of() {
  local t p
  while IFS= read -r t; do
    p=$(sa_thread_json "$t" | jq -r '.projectId // empty' 2>/dev/null)
    [ -z "$p" ] || { printf '%s\n' "$p"; return 0; }
  done < <(jq -r --arg r "$1" "$sa_jq_norm"'[.entries[] | select((.repo // "" | norm_repo) == ($r | norm_repo)
      and .environment_id == null and (.thread // "") != "")] | sort_by(.launched_at // "") | reverse | .[].thread' "$ledger")
  return 1
}
# undo <key> <waiting row>: drop the entry launch wrote and put its waiting row back as it was,
# then free the lock, which `launch.sh` and `status.sh` take next
undo() {
  sa_update "$ledger" 'del(.entries[$k]) | .waiting = ((.waiting // []) + [$w | select(. != null)])' --arg k "$1" --argjson w "$2"
  sa_unlock
}

# 3. launch
qread=''
if [ -n "$fleet" ] && [ -n "$quota" ] && [ -n "$machine" ] && [ -n "$own" ]; then
  while IFS= read -r key; do
    needed "$key" && continue
    tried=$(jq -c --arg k "$key" '. + [$k]' <<<"$tried")
    wrow=$(jq -c --arg k "$key" "$sa_jq_norm"'[(.waiting // [])[] | select((.key | norm_repo) == ($k | norm_repo))] | first' "$ledger")
    scope=()
    while IFS= read -r a; do scope+=("$a"); done < <(jq -r 'if (.areas // []) == [] then "--whole-repo" else .areas[] | "--area", . end' <<<"$wrow")
    project=$(project_of "${key%#*}") || { escalate "$key" no-project '{}'; continue; }
    [ -n "$qread" ] || { bash "$here/quota.sh" --fleet "$fleet" --save "$quota" --wake "wake-${SA_WAKE_ID:-$(sa_now_s)}" >/dev/null 2>&1; qread=1; }
    lf="$(dirname "$ledger")/launch-$(tr '/#' '--' <<<"$key").json"
    ans=$(bash "$here/launch.sh" "$key" --fleet "$fleet" --ledger "$ledger" --quota "$quota" --machine "$machine" \
      --thread "$own" "${scope[@]}" --out "$lf" 2>"$lf.err"); lrc=$?
    ans=$(sa_json_line "$ans")
    lerr=$(tail -3 "$lf.err" 2>/dev/null); rm -f "$lf.err"
    if [ "$lrc" -ne 0 ] || [ "$(jq -r .launch <<<"$ans" 2>/dev/null)" != true ]; then
      # No answer line (launch died) reads as `error`, its stderr's tail the detail.
      [ -n "$ans" ] || ans=null
      reason=$(jq -r '.reason // "error"' <<<"$ans" 2>/dev/null); [ -n "$reason" ] || reason=error
      [ "$reason" = waiting ] && continue
      case $reason in
        no_owner_skill|no_instance|stale_ship) word=${reason//_/-} ;;
        *) word=launch ;;
      esac
      escalate "$key" "$word" "$(jq -c --arg r "$reason" --arg e "$lerr" '{launch: $r, detail: .detail, error: (.error // (if .reason == null and $e != "" then $e else null end))}' <<<"$ans" 2>/dev/null \
        || jq -cn --arg r "$reason" --arg e "$lerr" '{launch: $r, detail: null, error: (if $e == "" then null else $e end)}')"
      continue
    fi
    env=$(jq -r '.args.environmentId // empty' <<<"$ans")
    if [ -n "$env" ]; then
      undo "$key" "$wrow"
      escalate "$key" launch "$(jq -c '{launch: "remote", machine: .record.machine, environment_id: .args.environmentId}' <<<"$ans")"
      continue
    fi
    targs=()
    while IFS= read -r a; do targs+=("$a"); done < <(jq -r '.args as $a | $a.modelSelection as $m
      | ["--title", $a.title, "--provider", $m.instanceId, "--model", $m.model]
        + [($m.options // [])[] | "--option", "\(.id)=\(.value)"]
        + (if $a.workspaceStrategy.type == "worktree" then ["--worktree",
            (if $a.workspaceStrategy.startFromOrigin == true then "origin/" else "" end) + $a.workspaceStrategy.baseRef,
            "--branch", $a.workspaceStrategy.branch] else [] end)
      | .[] | tostring' <<<"$ans")
    started=$(jq -r '.args.message' <<<"$ans" | t3 thread start "$project" - "${targs[@]}" --json 2>&1); src=$?
    tid=$(sa_json_line "$started" | jq -r '.threadId // empty' 2>/dev/null)
    if [ "$src" -ne 0 ] || [ -z "$tid" ]; then
      undo "$key" "$wrow"
      escalate "$key" launch "$(jq -cn --arg e "$(tail -3 <<<"$started")" --argjson c "$src" '{launch: "start-failed", exit: $c, error: $e}')"
      continue
    fi
    # T3 creates a worktree launch's worktree after `thread start` returns: wait for its path
    wtp='' n=0
    if [ "$(jq -r '.args.workspaceStrategy.type // empty' <<<"$ans")" = worktree ]; then
      while :; do
        wtp=$(sa_thread_json "$tid" 2>/dev/null | jq -r '.worktreePath // empty' 2>/dev/null)
        if [ -n "$wtp" ] || [ "$n" -ge "${SA_WORKTREE_WAIT:-10}" ]; then break; fi
        sleep 1; n=$((n + 1))
      done
    fi
    rec=$(bash "$here/launch.sh" record --launch "$lf" --thread "$tid" --ledger "$ledger" ${fleet:+--fleet "$fleet"} \
      ${wtp:+--worktree "$wtp"} 2>&1) || {
      escalate "$key" launch "$(jq -cn --arg t "$tid" --arg f "$lf" --arg e "$(tail -3 <<<"$rec")" '{launch: "record-failed", thread: $t, launch_file: $f, error: $e}')"
      continue
    }
    launched=$(jq -c --arg k "$key" --arg t "$tid" '. + [{key: $k, thread: $t}]' <<<"$launched")
  done < <(jq -r '.ready[]? | select(.key | startswith("task:") | not) | .key' <<<"$summary")
fi

# 4. the watcher
start_watcher

# 5. the answer
if [ "$launched" != '[]' ]; then
  after=$(jq -c '.status // null' "$ledger")
  sa_update "$ledger" '.status = $s' --argjson s "$before"; sa_unlock
  if st=$(bash "$here/status.sh" --ledger "$ledger" ${spass[@]+"${spass[@]}"}); then
    # shellcheck disable=SC2154  # sa_jq_wake_text comes from lib/posture.sh
    text=$(jq -r "$sa_jq_wake_text"'wake_text' <<<"$st")
  else
    # a failed status keeps reconcile's text, so the ledger keeps the status record that text came from
    sa_update "$ledger" '.status = $s' --argjson s "$after"; sa_unlock
  fi
fi
held=$(sa_held "$ledger")
jq -cn --argjson s "$summary" --argjson held "$held" --argjson w "$watcher" --argjson esc "$esc" --argjson settle "$settle" \
  --argjson finished "$done_keys" --argjson tried "$tried" --argjson removed "$removed" --argjson launched "$launched" \
  "$sa_jq_norm$sa_jq_changed"'
  ($s | .cleanup = [(.cleanup // [])[] | select(.key as $k | $finished | index($k) | not)]
      | .ready = [(.ready // [])[] | select(.key as $k | $tried | index($k) | not)]
      | .escalate = ((.escalate // []) + $esc) | .settle = $settle) as $left
  | ($left | .entries = [(.entries // [])[] | .from = .stage] | .status = ((.status // {}) + {block: "", raised: []})
     | changed($held; true)) as $c
  | {watcher: $w, acted: {removed: $removed, launched: $launched}, changed: $c, end_turn: ($w.running and ($c | not)),
     summary: (if $c then $left else null end), skill: $s.skill}' || exit 2
printf '%s\n' "$text"
