# The poll of `need-thread.sh` (#1398), sourced after lib/need-thread.sh: every need thread read
# once. Each write is made under the ledger lock against the ledger read again (`nt_still`), so a
# second poll running at once (the watcher's and reconcile's), or a write made since this poll read
# the ledger, records nothing twice.

# shellcheck disable=SC2154,SC2034  # ledger, doc and the sa_jq_* come from the caller and _lib.sh; need-thread.sh prints nt_result

# nt_answer_of <show line>: {answer: "<n>" or "other", words} when the last nonblank line of the
# newest assistant message reads `Answer: <n>` or `Answer: other`, markdown around it left out (a
# quote mark, backticks, bold, a closing period), else null; words are the lines above it, trimmed.
# A message whose text is an array of parts reads as those parts joined.
nt_answer_of() {
  jq -c '([.messages[]? | select(.role == "assistant")] | last | .text // ""
      | if type == "string" then . elif type == "array" then map(if type == "string" then . else (.text? // "" | tostring) end) | join("\n") else "" end) as $t
    | ($t | split("\n") | map(select(test("\\S")))) as $l
    | ($l | last // "" | gsub("^[\\s>*_`]+|[\\s*_`.]+$"; "")) as $last
    | if ($last | test("^Answer: ([0-9]+|other)$")) then {answer: ($last | sub("^Answer: "; "")),
        words: ($l[:-1] | join("\n") | gsub("^\\s+|\\s+$"; ""))} else null end' <<<"$1"
}

# nt_still <key> <id> <current|closing>: under the lock, the ledger read again, whether the need
# <key> still holds <id> as its current thread with no answer, or in `closing` not yet dropped.
nt_still() {
  sa_lock "$ledger"; sa_read "$ledger"
  jq -e --arg k "$1" --arg i "$2" --arg w "$3" "$sa_jq_norm"'any(((.needs // []) + (.cleared_needs // []))[]
      | select((.key | norm_repo) == ($k | norm_repo)) | .need_thread // {};
      if $w == "current" then .id == $i and .answer == null else any((.closing // [])[]; .id == $i and (.dropped | not)) end)' \
    <<<"$doc" >/dev/null
}

# nt_record <need> <answer> <closed id, or "">: judge an `Answer:` line against the need's options.
# One in range becomes the need's answer and a ruling and closes its current thread (why
# answered); one out of range is refused, closing the current thread it came from. One read in a
# closed thread (<closed id>) is consumed there (marked dropped). Adds its line to $new.
nt_record() {
  local j kind key
  key=$(jq -r .key <<<"$1")
  j=$(jq -c --argjson a "$2" "$sa_jq_norm$sa_jq_needs$sa_jq_need_thread"'nt_judge($a)' <<<"$1")
  kind=$(jq -r .kind <<<"$j")
  sa_update "$ledger" "$sa_jq_norm$sa_jq_needs"'(.needs |= map(if (.key | norm_repo) == ($k | norm_repo) then
      (if $c == "" or $a != null then need_thread_close($w) else . end)
      | (if $a == null then . else .need_thread.answer = $a end)
      | (if $c == "" then . else .need_thread.closing |= map(if .id == $c then .dropped = true else . end) end)
    else . end)) | (if $r == null then . else .rulings += [$r] end)' \
    --arg k "$key" --arg w "$kind" --arg c "$3" --argjson a "$(jq -c .answer <<<"$j")" \
    --argjson r "$([ "$kind" = answered ] && sa_ruling_row "$(jq -r .text <<<"$j")" || echo null)"
  new=$(jq -c --arg l "$(jq -r .text <<<"$j")" '. + [$l]' <<<"$new")
  nt_log "$kind" "$key" "$(jq -r .action <<<"$1")" "${3:-$(jq -r .need_thread.id <<<"$1")}" "$(jq -r '.need_thread.via // ""' <<<"$1")"
}

# nt_poll: retry each start that made no thread, then read every current thread and every thread
# in `closing`, once. Leaves $nt_result {new, owed}: `new` the lines to tell (an answer recorded or
# refused, a late answer dropped), `owed` a `need-answered` row for each need holding an answer and
# a `need-thread-cleanup` row for each thread still in `closing`. A thread that cannot be read is
# skipped until the next poll; one the CLI says is no longer available (deleted) is let go.
nt_poll() {
  local row key id th rc ans now list why need started owed gone k
  new='[]'
  nt_config
  now=$(sa_now_s)
  sa_read "$ledger"
  # Each loop below lets go, at the top of each row, the lock its last write (nt_raise, nt_still,
  # sa_update) took, so a start or a thread read never runs under a lock taken for another need:
  # a writer waiting on it gives up after 30 seconds.
  while IFS= read -r k; do sa_unlock; nt_raise "$k" false; done \
    < <(jq -r '(.needs // [])[] | select(.need_thread.retry == true and (.need_thread.id // null) == null) | .key' <<<"$doc")
  # an ask that may have made a thread it did not name gets the fallback once the wait has passed
  sa_read "$ledger"
  while IFS= read -r k; do
    sa_unlock; sa_lock "$ledger"; sa_read "$ledger"
    row=$(jq -c --arg k "$k" "$sa_jq_norm"'first((.needs // [])[] | select((.key | norm_repo) == ($k | norm_repo)
      and .need_thread.unknown == true and (.need_thread.id // null) == null and .need_thread.answer == null)) // empty' <<<"$doc")
    [ -z "$row" ] || nt_launch "$row" "$(jq -r .need_thread.title <<<"$row")" "" ""
  done < <(jq -r --argjson now "$now" --argjson w "$need_wait" "$sa_jq_iso"'(.needs // [])[]
    | select(.need_thread.unknown == true and (.need_thread.id // null) == null and $now - (.need_thread.started | iso_s) > $w) | .key' <<<"$doc")
  sa_read "$ledger"
  while IFS= read -r row; do
    sa_unlock
    key=$(jq -r .key <<<"$row") id=$(jq -r .need_thread.id <<<"$row")
    th=$(sa_thread_line "$id" --messages 1); rc=$?
    if [ "$rc" -eq 3 ]; then
      nt_still "$key" "$id" current || continue
      sa_update "$ledger" "$sa_jq_norm"'.needs |= map(if (.key | norm_repo) == ($k | norm_repo) then .need_thread.id = null else . end)' --arg k "$key"
      nt_log gone "$key" "$(jq -r .action <<<"$row")" "$id" ""
      continue
    fi
    [ "$rc" -eq 0 ] || continue
    ans=$(nt_answer_of "$th")
    if [ "$ans" != null ]; then
      nt_still "$key" "$id" current && nt_record "$row" "$ans" ""
    elif [ "$(jq -r .need_thread.via <<<"$row")" = ask ] && [ "$(jq -r .need_thread.asked <<<"$row")" != true ]; then
      started=$(jq -r "$sa_jq_iso"'.need_thread.started | iso_s' <<<"$row")
      if [ "$(jq -r '.thread.pendingRequestCount // 0' <<<"$th")" -ge 1 ]; then
        nt_still "$key" "$id" current || continue
        sa_update "$ledger" "$sa_jq_norm"'.needs |= map(if (.key | norm_repo) == ($k | norm_repo) then .need_thread.asked = true else . end)' --arg k "$key"
        nt_log asked "$key" "$(jq -r .action <<<"$row")" "$id" ask
      elif [ "$started" != null ] && [ $((now - started)) -gt "$need_wait" ]; then
        nt_still "$key" "$id" current && nt_launch "$row" "$(jq -r .need_thread.title <<<"$row")" "" no-question
      fi
    fi
  done < <(jq -c '(.needs // [])[] | select((.need_thread.id // null) != null)' <<<"$doc")
  # The threads closed. An answer in one closed by the reminder, the fallback or `back` is still
  # the first answer to an open need and is recorded; any other is dropped once with one line. One
  # settled with nothing pending, archived or deleted leaves.
  sa_read "$ledger"
  while IFS= read -r row; do
    sa_unlock
    list=$(jq -r .list <<<"$row") key=$(jq -r .key <<<"$row") id=$(jq -r .id <<<"$row") why=$(jq -r .why <<<"$row")
    th=$(sa_thread_line "$id" --messages 1); rc=$?
    [ "$rc" -eq 0 ] || [ "$rc" -eq 3 ] || continue
    gone=true
    [ "$rc" -eq 3 ] || gone=$(jq -r '.thread.archived == true or ((.thread.pendingRequestCount // 0) == 0 and .thread.settled == true)' <<<"$th")
    # a thread closed as answered or refused holds the answer already judged
    if [ "$rc" -eq 0 ] && [ "$why" != answered ] && [ "$why" != refused ] && [ "$(jq -r .dropped <<<"$row")" != true ] \
        && ans=$(nt_answer_of "$th") && [ "$ans" != null ] \
        && nt_still "$key" "$id" closing; then
      need=$(jq -c --arg k "$key" "$sa_jq_norm"'first((.needs // [])[] | select((.key | norm_repo) == ($k | norm_repo))) // null' <<<"$doc")
      case $list:$why in
        needs:reminder|needs:no-question|needs:back) [ "$(jq -c .need_thread.answer <<<"$need")" = null ] ;;
        *) false ;;
      esac && nt_record "$need" "$ans" "$id" || {
        sa_update "$ledger" "$sa_jq_norm"'.[$l] |= map(if (.key | norm_repo) == ($k | norm_repo) then
            .need_thread.closing |= map(if .id == $i then .dropped = true else . end) else . end)' --arg l "$list" --arg k "$key" --arg i "$id"
        new=$(jq -c --arg l "$key: dropped a late answer in need thread $id: $(case $why in cleared) echo "the need was cleared" ;; replaced) echo "the need was asked again" ;; *) echo "the need was already answered elsewhere" ;; esac)" '. + [$l]' <<<"$new")
        nt_log late "$key" "$(jq -r .action <<<"$row")" "$id" ""
      }
    fi
    [ "$gone" = true ] || continue
    nt_log "$([ "$rc" -eq 3 ] && echo gone || echo settled)" "$key" "$(jq -r .action <<<"$row")" "$id" ""
    sa_update "$ledger" "$sa_jq_norm"'.[$l] |= map(if (.key | norm_repo) == ($k | norm_repo) then
        .need_thread.closing |= map(select(.id != $i)) else . end)' --arg l "$list" --arg k "$key" --arg i "$id"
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
