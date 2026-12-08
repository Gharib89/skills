# Need threads (#1398, decisions #1363 and #1364), sourced after `_lib.sh` by `need-thread.sh` and
# `status.sh`. A phone notification shows a thread's title and `Input`, `Approval` or `Done`,
# never a word of the message, so while the owner is away a blocking need printed in the pinned
# thread looks like any other turn end. While the posture is away, a blocking need is also
# started as its own small thread, a need thread, that asks the owner one question: a pending
# question shows as `Input`. The thread ends on `Answer: <n>` (or `Answer: other` with the
# owner's words above it), which `nt_poll` reads. The thread is a field on the need
# (`need_thread`, never an entry), {id, title, via: ask|notify, started, asked, answer, retry,
# [unknown,] [starting,] closing: [{id, why, dropped}]}: `starting` {at, pid[, why]} a start in
# flight (nt_launch), `id` the one current thread (null once closed), `retry`
# true when no start made a thread, so each poll starts it again, `unknown` true when an ask may
# have made a thread it did not name, so a poll runs the fallback after the wait, `closing` the
# threads the pinned thread's super agent still has to answer as "answered elsewhere" and settle,
# which is the cleanup row until `nt_poll` reads each of them settled. It reads the caller's
# $ledger and $fleet, and writes `need-threads.jsonl` beside the ledger.

# shellcheck disable=SC2154  # ledger, fleet, doc and the sa_jq_* come from the caller and _lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/posture.sh" || { printf '{"error":"cannot source lib/posture.sh"}\n'; exit 2; }

# sa_need_thread_read <fleet>: the fleet file's `need_thread` into $need_cmd and $need_fallback,
# the commands that start a need thread (run by `bash -c` with the message on stdin and the
# need's title and project in $SA_NEED_TITLE and $SA_NEED_PROJECT), and $need_wait, the seconds a
# start may take to reach its pending request. A default each when the file or the key is absent.
# Not through `route`: an alert must not wait on quota pacing (#1364). A need_thread that is no
# object, holds an empty command or fallback, or a wait that is not whole seconds is refused by name.
# shellcheck disable=SC2034,SC2016  # read below; the $SA_NEED_* words are for the command's own shell
sa_need_thread_read() {
  need_cmd='t3 thread start "$SA_NEED_PROJECT" - --title "$SA_NEED_TITLE" --provider claudeAgent --model claude-haiku-5-5 --json'
  need_fallback='t3 thread start "$SA_NEED_PROJECT" - --title "$SA_NEED_TITLE" --provider codex --model gpt-6-luna --json' need_wait=300
  [ -f "$1" ] || return 0
  jq -e '(.need_thread // null) as $n | $n == null or ($n | type == "object"
      and ((.command // "x") | type == "string" and length > 0) and ((.fallback // "x") | type == "string" and length > 0)
      and ((.wait // 300) | type == "number" and . >= 1 and . == floor))' "$1" >/dev/null 2>&1 \
    || sa_tooling "$1: need_thread must be an object with a non-empty command and fallback and a wait of whole seconds, 1 or more"
  need_cmd=$(jq -r --arg d "$need_cmd" '.need_thread.command // $d' "$1") need_fallback=$(jq -r --arg d "$need_fallback" '.need_thread.fallback // $d' "$1")
  need_wait=$(jq -r '.need_thread.wait // 300' "$1")
}

# The words of a need thread, on a need: its title (the action as a question, or for the one
# reminder the ticket first), the message that asks the owner (the chip is the reason cut to the
# 12 characters the ask tool takes, the options the need's labels with their consequences in the
# needs-you order), and the judgement of an `Answer:` line `$a` {answer, words} against its options.
sa_jq_need_thread='
  def nt_question: (.action | sub("[?]$"; "")) + "?";
  def nt_title($rem): if $rem then need_ticket + " still needs you: "
      + (.action | sub("[?]$"; "") | split(" ") | del(.[1]) | join(" ") | (.[:1] | ascii_downcase) + .[1:]) + "?"
    else nt_question end;
  def nt_ask: "Ask the owner exactly one question with your question tool, wait for the answer, and do nothing else: run no other tools.\n\n"
    + "Header (chip): \(.reason // "need" | .[:12])\n"
    + "Question: \(nt_question)" + (if (.why // "") == "" then "" else " Why: " + (.why | if test("[.!?]$") then . else . + "." end) end) + "\n"
    + "Options, in this order, each a label with its consequence as its description:\n"
    + ([.options | to_entries[] | "\(.key + 1). \(.value.label)" + (if .value.consequence then ": \(.value.consequence)" else "" end)] | join("\n"))
    + "\n\nAfter the answer, end your reply on the exact last line `Answer: <n>`, <n> the number of the option chosen. If the owner answers in their own words instead, write those words, then end on the exact last line `Answer: other`.";
  def nt_judge($a): need_ticket as $t | (.options | length) as $m
    | if $a.answer == "other" then {kind: "answered", answer: {other: $a.words},
        text: "\($t): the owner answered in their own words in its need thread: \($a.words | gsub("\n"; " "))"}
      else ($a.answer | tonumber) as $n
        | if $n >= 1 and $n <= $m then .options[$n - 1] as $o
          | {kind: "answered", answer: {option: $n, label: $o.label, consequence: $o.consequence},
             text: "\($t): the owner answered \($n) (\($o.label)) in its need thread"}
        else {kind: "refused", answer: null, text: "\(.key): Answer: \($n) refused: its options are 1 to \($m)"} end end;'

nt_now() { jq -rn --argjson s "$(sa_now_s)" '$s | todate'; }

# nt_log <event> <key> <action> <thread> <via>: a line of `need-threads.jsonl`, which the scorecard counts.
nt_log() {
  jq -cn --arg at "$(nt_now)" --arg e "$1" --arg k "$2" --arg a "$3" --arg t "$4" --arg v "$5" \
    '{at: $at, event: $e, key: $k, action: $a, thread: (if $t == "" then null else $t end), via: (if $v == "" then null else $v end)}' \
    >> "$(dirname "$ledger")/need-threads.jsonl" || sa_tooling "$(dirname "$ledger")/need-threads.jsonl: cannot append"
}

nt_config() { [ -n "${need_cmd:-}" ] || sa_need_thread_read "$fleet"; }

# nt_project: the project of the ledger's own thread, else $T3CODE_THREAD_ID; empty when unreadable.
nt_project() {
  local t
  t=$(jq -r '.own_thread // empty' <<<"$doc"); t=${t:-${T3CODE_THREAD_ID:-}}
  [ -z "$t" ] || sa_thread_json "$t" | jq -r '.projectId // empty' 2>/dev/null
  return 0
}

# nt_run <command> <title> <message>: the thread id the command prints within 30 seconds. With no
# id read, exit 1 when the command failed, so no thread was made and the fallback may start one,
# and exit 2 when it exited 0 or timed out, so a thread may exist (a host create posts once) and
# the fallback waits for `need_thread.wait` to pass, as for a start that never asks.
nt_run() {
  local out rc
  out=$(SA_NEED_TITLE=$2 SA_NEED_PROJECT=$nt_project_id sa_bounded 30 bash -c "$1" <<<"$3" 2>/dev/null); rc=$?
  out=$(sa_json_line "$out" | jq -r '.threadId // empty' 2>/dev/null)
  [ -z "$out" ] || { printf '%s\n' "$out"; return 0; }
  case $rc in 0|124) return 2 ;; *) return 1 ;; esac
}

# nt_set <key> <why the old id closes, or ""> <new id, or ""> <via> <title> <retry>: the need's new
# current thread, the old id (if any) moved to `closing` first, so one need never has two open
# questions. <retry> `true` marks a start that made no thread, which each poll tries again;
# `unknown` one that may have made a thread it did not name, whose fallback a poll runs once
# `need_thread.wait` has passed.
nt_set() {
  sa_update "$ledger" "$sa_jq_norm$sa_jq_needs"'.needs |= map(if (.key | norm_repo) == ($k | norm_repo) then
      (if $w == "" then . else need_thread_close($w) end)
      | .need_thread = {id: (if $i == "" then null else $i end), title: $t, via: (if $i == "" then null else $v end), started: $now,
          asked: false, answer: null, retry: ($r == "true"), closing: (.need_thread.closing // [])}
        + (if $r == "unknown" then {unknown: true} else {} end)
    else . end)' --arg k "$1" --arg w "$2" --arg i "$3" --arg v "$4" --arg t "$5" --arg r "$6" --arg now "$(nt_now)"
}

# nt_launch <need json> <title> <ask message, or "" for the fallback alone> <why the old id closes, or "">:
# start the need's thread with the ask command, and the notify-only fallback at once when that
# command failed. Both failing leaves no current thread, a `failed` log line and `retry`; an ask
# that may have made a thread it did not name leaves an `unknown` line and `unknown`, for the
# poll's fallback after the wait; a fallback alone that did so starts nothing more.
# The caller holds the ledger lock, $doc read under it. A start is up to three T3 calls of 30
# seconds (unbounded where `timeout` is missing), past the 30 seconds a waiting ledger writer
# gives up after, so the lock only claims the need (`starting`) and is let go for the start; the
# result is written under it again, and only while the claim is still this start's (the mark goes
# last, shell-state.md). A claim younger than 120 seconds is a start in flight: nothing starts
# (with `timeout`, a start is at most 90 seconds: the project read, the ask and the fallback).
# A claim an answer, `unneed`, a new action or `back` took over closes the thread made. A ledger
# it cannot read after the start exits 2 naming the thread, whose claim frees after 120 seconds.
# Leaves $nt_result {key, started, thread, via}.
nt_launch() {
  local need=$1 title=$2 key action id='' via='' ev rc=1 claim at
  key=$(jq -r .key <<<"$need") action=$(jq -r .action <<<"$need")
  nt_config
  jq -e --arg k "$key" --argjson now "$(sa_now_s)" "$sa_jq_norm$sa_jq_iso"'any((.needs // [])[]; (.key | norm_repo) == ($k | norm_repo)
      and (.need_thread.starting.at // null) != null and $now - (.need_thread.starting.at | iso_s) < 120)' <<<"$doc" >/dev/null
  case $? in 0) return 0 ;; 1) ;; *) sa_tooling "$ledger: cannot read the start claim of $key" ;; esac
  claim=$(jq -cn --arg at "$(nt_now)" --argjson p "$$" '{at: $at, pid: $p}')
  sa_update "$ledger" "$sa_jq_norm"'.needs |= map(if (.key | norm_repo) == ($k | norm_repo) then .need_thread.starting = $c else . end)' --arg k "$key" --argjson c "$claim"
  sa_unlock
  nt_project_id=$(nt_project)
  if [ -n "$3" ]; then id=$(nt_run "$need_cmd" "$title" "$3"); rc=$?; [ "$rc" -ne 0 ] || via=ask; fi
  if [ "$rc" -eq 1 ]; then
    id=$(nt_run "$need_fallback" "$title" "Reply with exactly this line and do nothing else, run no tools: $title"); rc=$?
    [ "$rc" -ne 0 ] || via=notify
  fi
  [ "$rc" -eq 0 ] || id=''
  sa_lock "$ledger"; sa_read "$ledger"
  # where the need is now: [list, index, the claim's why] (why "mine" while the claim is this one's)
  at=$(jq -c --arg k "$key" --argjson c "$claim" "$sa_jq_norm"'first(((.needs // []) | to_entries[] | ["needs", .key, .value]),
      ((.cleared_needs // []) | to_entries | reverse[] | ["cleared_needs", .key, .value])
    | select((.[2].key | norm_repo) == ($k | norm_repo))
    | .[2].need_thread.starting as $s | [.[0], .[1], if $s == $c then "mine" else ($s.why // (if .[0] == "needs" then "replaced" else "cleared" end)) end]) // null' <<<"$doc") \
    || sa_tooling "$ledger: cannot find $key after its start (thread ${id:-none})"
  if [ "$(jq -r '.[2]? // ""' <<<"$at")" = mine ]; then
    nt_set "$key" "$4" "$id" "$via" "$title" "$(case $rc in 1) echo true ;; 2) [ -n "$3" ] && echo unknown || echo false ;; *) echo false ;; esac)"
  elif [ "$at" != null ]; then
    sa_update "$ledger" '.[$a[0]][$a[1]].need_thread |= ((if .starting.pid == $c.pid and .starting.at == $c.at then del(.starting) else . end)
      | if $i == "" then . else .closing = ((.closing // []) + [{id: $i, why: $a[2], dropped: false}]) end)' --argjson a "$at" --argjson c "$claim" --arg i "$id"
  fi
  case $via:$rc in ask:*) ev=started ;; notify:*) ev=fallback ;; *:1) ev=failed ;; *) ev=unknown ;; esac
  nt_log "$ev" "$key" "$action" "$id" "$via"
  nt_result=$(jq -cn --arg k "$key" --arg t "$id" --arg v "$via" '{key: $k, started: ($t != ""), thread: (if $t == "" then null else $t end), via: (if $v == "" then null else $v end)}')
}

# nt_raise <key> <true|false, a reminder>: start the need's thread when the posture is away (and
# not carried into off hours) and the need is open, blocking, has options (an `--answer-in` need
# is answered in its own thread), has no answer, and its own entry's thread has no pending
# request (it already shows as `Input`). A first alert starts only a need with no current
# thread; a reminder moves the current thread to closing first. It reads and claims under the
# ledger lock (nt_launch), so a raise from `status` and one from `away` never both start. Leaves $nt_result.
nt_raise() {
  local key=$1 rem=$2 need post
  nt_result=$(jq -cn --arg k "$key" '{key: $k, started: false, thread: null, via: null}')
  sa_lock "$ledger"; sa_read "$ledger"
  need=$(jq -c --arg k "$key" "$sa_jq_norm"'(first((.needs // [])[] | select((.key | norm_repo) == ($k | norm_repo))) // null) as $n
    | if $n == null then null else $n + {pending: (first((.entries // {})[] | select((.key | norm_repo) == ($k | norm_repo)) | .observed.pending // 0) // 0)} end' <<<"$doc")
  post=$(sa_posture "$ledger" "$fleet") || { printf '%s\n' "$post"; exit 2; }
  jq -e --argjson p "$post" --argjson rem "$rem" "$sa_jq_norm$sa_jq_needs"'. != null and $p.kind == "away" and $p.quiet != true and need_blocking
    and ((.options // []) | length) > 0 and .answer_in == null and .need_thread.answer == null and .pending <= 0
    and ($rem or (.need_thread.id // null) == null)' <<<"$need" >/dev/null || return 0
  nt_launch "$need" "$(jq -r --argjson r "$rem" "$sa_jq_norm$sa_jq_needs$sa_jq_need_thread"'nt_title($r)' <<<"$need")" \
    "$(jq -r "$sa_jq_norm$sa_jq_needs$sa_jq_need_thread"'nt_ask' <<<"$need")" "$([ "$rem" = true ] && echo reminder)"
}

# nt_away: raise every open blocking need that has no current thread. Leaves $nt_started, the
# {key, started, thread, via} of each thread it started.
nt_away() {
  local k
  nt_started='[]'
  sa_read "$ledger"
  while IFS= read -r k; do
    sa_unlock; nt_raise "$k" false
    nt_started=$(jq -c --argjson r "$nt_result" '. + [$r | select(.started)]' <<<"$nt_started")
  done < <(jq -r "$sa_jq_norm$sa_jq_needs"'(.needs // [])[] | select(need_blocking and (.need_thread.id // null) == null) | .key' <<<"$doc")
}

# nt_back: every open need's current thread to closing (why back), and any start in flight
# marked so its thread closes too. Leaves $nt_closed, the keys of the current threads closed.
nt_back() {
  sa_read "$ledger"
  nt_closed=$(jq -c '[(.needs // [])[] | select((.need_thread.id // null) != null) | .key]' <<<"$doc")
  [ "$nt_closed" != '[]' ] || jq -e 'any((.needs // [])[]; (.need_thread.starting // null) != null)' <<<"$doc" >/dev/null || return 0
  sa_update "$ledger" "$sa_jq_norm$sa_jq_needs"'.needs |= map(need_thread_close("back"))'
}
