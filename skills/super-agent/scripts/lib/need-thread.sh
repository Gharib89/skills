# Need threads (#1398, decisions #1363 and #1364), sourced after `_lib.sh` by `need-thread.sh` and
# `status.sh`. A phone notification shows a thread's title and `Input`, `Approval` or `Done`,
# never a word of the message, so while the owner is away a blocking need printed in the pinned
# thread looks like any other turn end. While the posture is away, a blocking need is also
# started as its own small thread, a need thread, that asks the owner one question: a pending
# question shows as `Input`. The thread ends on `Answer: <n>` (or `Answer: other` with the
# owner's words above it), which `nt_poll` reads. The thread is a field on the need
# (`need_thread`, never an entry), {id, title, via: ask|notify, started, asked, answer,
# closing: [{id, why, dropped}]}: `id` the one current thread (null once closed), `closing` the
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

# nt_run <command> <title> <message>: the thread id the command prints, the `threadId` of the
# last stdout line that opens a JSON object; nothing and exit 1 for a command that failed.
nt_run() {
  local out
  out=$(SA_NEED_TITLE=$2 SA_NEED_PROJECT=$nt_project_id bash -c "$1" <<<"$3" 2>/dev/null) || return 1
  grep '^{"' <<<"$out" | tail -1 | jq -r '.threadId // empty' 2>/dev/null
}

# nt_show <id>: the need thread's `t3 thread show` answer line, its newest message included; exit
# 1 when it cannot be read, which a poll skips.
nt_show() {
  local raw line
  raw=$(t3 thread show "$1" --json --messages 1 2>/dev/null </dev/null) || return 1
  line=$(grep '^{"' <<<"$raw" | tail -1)
  jq -e '(.thread | type) == "object"' <<<"$line" >/dev/null 2>&1 || return 1
  printf '%s\n' "$line"
}

# nt_answer_of <show line>: {answer: "<n>" or "other", words} when the last nonblank line of the
# newest assistant message is exactly `Answer: <n>` or `Answer: other` (words: the lines above
# it, trimmed), else null.
nt_answer_of() {
  jq -c '([.messages[]? | select(.role == "assistant")] | last | .text // "") as $t
    | ($t | split("\n") | map(select(test("\\S")))) as $l | ($l | last // "" | gsub("^\\s+|\\s+$"; "")) as $last
    | if ($last | test("^Answer: ([0-9]+|other)$")) then {answer: ($last | sub("^Answer: "; "")),
        words: ($l[:-1] | join("\n") | gsub("^\\s+|\\s+$"; ""))} else null end' <<<"$1"
}

# nt_set <key> <why the old id closes, or ""> <new id, or ""> <via> <title>: the need's new
# current thread, the old id (if any) moved to `closing` first, so one need never has two open questions.
nt_set() {
  sa_update "$ledger" "$sa_jq_norm$sa_jq_needs"'.needs |= map(if (.key | norm_repo) == ($k | norm_repo) then
      (if $w == "" then . else need_thread_close($w) end)
      | .need_thread = {id: (if $i == "" then null else $i end), title: $t, via: (if $i == "" then null else $v end), started: $now,
          asked: false, answer: null, closing: (.need_thread.closing // [])}
    else . end)' --arg k "$1" --arg w "$2" --arg i "$3" --arg v "$4" --arg t "$5" --arg now "$(nt_now)"
}

# nt_launch <need json> <title> <ask message, or "" for the fallback alone> <why the old id closes, or "">:
# start the need's thread with the ask command, and the notify-only fallback at once when that
# command fails or prints no id; both failing leaves the need with no current thread and a `failed` log line.
# Leaves $nt_result {key, started, thread, via}.
nt_launch() {
  local need=$1 title=$2 key action id='' via='' ev
  key=$(jq -r .key <<<"$need") action=$(jq -r .action <<<"$need")
  nt_config
  nt_project_id=$(nt_project)
  if [ -n "$3" ] && id=$(nt_run "$need_cmd" "$title" "$3") && [ -n "$id" ]; then via=ask
  elif id=$(nt_run "$need_fallback" "$title" "Reply with exactly this line and do nothing else, run no tools: $title") && [ -n "$id" ]; then via=notify
  else id=''; fi
  nt_set "$key" "$4" "$id" "$via" "$title"
  case $via in ask) ev=started ;; notify) ev=fallback ;; *) ev=failed ;; esac
  nt_log "$ev" "$key" "$action" "$id" "$via"
  nt_result=$(jq -cn --arg k "$key" --arg t "$id" --arg v "$via" '{key: $k, started: ($t != ""), thread: (if $t == "" then null else $t end), via: (if $v == "" then null else $v end)}')
}

# nt_raise <key> <true|false, a reminder>: start the need's thread when the posture is away (and
# not carried into off hours) and the need is open, blocking, has options (an `--answer-in` need
# is answered in its own thread), has no answer, and its own entry's thread has no pending
# request (it already shows as `Input`). A first alert starts only a need with no current
# thread; a reminder moves the current thread to closing first. Leaves $nt_result.
nt_raise() {
  local key=$1 rem=$2 need post
  nt_result=$(jq -cn --arg k "$key" '{key: $k, started: false, thread: null, via: null}')
  sa_read "$ledger"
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
    nt_raise "$k" false
    nt_started=$(jq -c --argjson r "$nt_result" '. + [$r | select(.started)]' <<<"$nt_started")
  done < <(jq -r "$sa_jq_norm$sa_jq_needs"'(.needs // [])[] | select(need_blocking and (.need_thread.id // null) == null) | .key' <<<"$doc")
}

# nt_back: every open need's current thread to closing (why back). Leaves $nt_closed, their keys.
nt_back() {
  sa_read "$ledger"
  nt_closed=$(jq -c '[(.needs // [])[] | select((.need_thread.id // null) != null) | .key]' <<<"$doc")
  [ "$nt_closed" = '[]' ] || sa_update "$ledger" "$sa_jq_norm$sa_jq_needs"'.needs |= map(need_thread_close("back"))'
}

# nt_poll: read every current thread and every thread in `closing`, once. Leaves $nt_result
# {new, owed}: `new` the lines to tell (an answer recorded, an answer refused, a late answer
# dropped), `owed` a `need-answered` row for each need holding an answer and a `need-thread-cleanup`
# row for each thread still in `closing`. An unreadable thread is skipped until the next poll.
nt_poll() {
  local row key id th ans j kind new='[]' now list why dropped drop gone started owed
  nt_config
  now=$(sa_now_s)
  sa_read "$ledger"
  while IFS= read -r row; do
    key=$(jq -r .key <<<"$row") id=$(jq -r .need_thread.id <<<"$row")
    th=$(nt_show "$id") || continue
    ans=$(nt_answer_of "$th")
    if [ "$ans" != null ]; then
      j=$(jq -c --argjson a "$ans" "$sa_jq_norm$sa_jq_needs$sa_jq_need_thread"'nt_judge($a)' <<<"$row")
      kind=$(jq -r .kind <<<"$j")
      sa_update "$ledger" "$sa_jq_norm$sa_jq_needs"'(.needs |= map(if (.key | norm_repo) == ($k | norm_repo) then need_thread_close($w)
          | (if $a == null then . else .need_thread.answer = $a end) else . end)) | (if $r == null then . else .rulings += [$r] end)' \
        --arg k "$key" --arg w "$kind" --argjson a "$(jq -c .answer <<<"$j")" \
        --argjson r "$([ "$kind" = answered ] && sa_ruling_row "$(jq -r .text <<<"$j")" || echo null)"
      new=$(jq -c --arg l "$(jq -r .text <<<"$j")" '. + [$l]' <<<"$new")
      nt_log "$kind" "$key" "$(jq -r .action <<<"$row")" "$id" "$(jq -r .need_thread.via <<<"$row")"
    elif [ "$(jq -r .need_thread.via <<<"$row")" = ask ] && [ "$(jq -r .need_thread.asked <<<"$row")" != true ]; then
      started=$(jq -r "$sa_jq_iso"'.need_thread.started | iso_s' <<<"$row")
      if [ "$(jq -r .thread.pendingRequestCount <<<"$th")" -ge 1 ]; then
        sa_update "$ledger" "$sa_jq_norm"'.needs |= map(if (.key | norm_repo) == ($k | norm_repo) then .need_thread.asked = true else . end)' --arg k "$key"
        nt_log asked "$key" "$(jq -r .action <<<"$row")" "$id" ask
      elif [ "$started" != null ] && [ $((now - started)) -gt "$need_wait" ]; then
        nt_launch "$row" "$(jq -r .need_thread.title <<<"$row")" "" no-question
      fi
    fi
  done < <(jq -c '(.needs // [])[] | select((.need_thread.id // null) != null)' <<<"$doc")
  # the threads closed: a late answer is dropped once, and a settled one with nothing pending leaves
  sa_read "$ledger"
  while IFS= read -r row; do
    list=$(jq -r .list <<<"$row") key=$(jq -r .key <<<"$row") id=$(jq -r .id <<<"$row") why=$(jq -r .why <<<"$row") dropped=$(jq -r '.dropped // false' <<<"$row")
    th=$(nt_show "$id") || continue
    drop=false
    if [ "$dropped" != true ] && [ "$why" != answered ] && [ "$why" != refused ] && [ "$(nt_answer_of "$th")" != null ]; then
      drop=true
      new=$(jq -c --arg l "$key: dropped a late answer in need thread $id: the need was already answered elsewhere" '. + [$l]' <<<"$new")
      nt_log late "$key" "$(jq -r .action <<<"$row")" "$id" ""
    fi
    gone=$(jq -r '.thread.pendingRequestCount == 0 and .thread.settled == true' <<<"$th")
    [ "$drop" = true ] || [ "$gone" = true ] || continue
    [ "$gone" != true ] || nt_log settled "$key" "$(jq -r .action <<<"$row")" "$id" ""
    sa_update "$ledger" "$sa_jq_norm"'.[$l] |= map(if (.key | norm_repo) == ($k | norm_repo) and ((.need_thread.closing // []) | any(.id == $i)) then
        .need_thread.closing |= [.[] | if .id == $i then ((if $d then .dropped = true else . end) | select($g | not)) else . end] else . end)' \
      --arg l "$list" --arg k "$key" --arg i "$id" --argjson d "$drop" --argjson g "$gone"
  done < <(jq -c '((.needs // []) | map(.list = "needs")) + ((.cleared_needs // []) | map(.list = "cleared_needs"))
      | .[] | . as $n | (.need_thread.closing // [])[] | {list: $n.list, key: $n.key, action: $n.action, id, why, dropped}' <<<"$doc")
  sa_read "$ledger"
  owed=$(jq -c "$sa_jq_norm$sa_jq_needs"'. as $d
    | def thread($k): first(($d.entries // {})[] | select((.key | norm_repo) == ($k | norm_repo)) | .thread) // null;
    [(.needs // [])[] | select(.need_thread.answer != null) | {key, thread: thread(.key), reason: "need-answered",
        detail: (.need_thread.answer | if .option != null then "option \(.option) (\(.label))" + (if .consequence then ": \(.consequence)" else "" end)
          else "their own words: \(.other)" end)}]
    + [((.needs // []) + (.cleared_needs // []))[] | .key as $k | (.need_thread.closing // [])[]
        | {key: $k, thread: .id, reason: "need-thread-cleanup", detail: "answer its pending question as answered elsewhere, then settle it"}]' <<<"$doc")
  nt_result=$(jq -cn --argjson n "$new" --argjson o "$owed" '{new: $n, owed: $o}')
}
