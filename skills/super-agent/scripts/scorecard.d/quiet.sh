# The owner's absence in a day's row, sourced by `scorecard row` (scorecard/README.md defines both
# numbers): `messages.per_hour_not_typing`, from the transcripts' slim records, and `pushes`, from the
# T3 service log. Off hours and away come from the fleet file's work week and hours and from the
# posture file, as `lib/posture.sh` judges them; `pushes` counts those inside the away window too. It reads the caller's $fleet, $ledger, $doc, $thread
# and $slim, and `card_quiet <day>` adds both numbers, `pushes_linked` and `needs.away` (need-threads.sh), to the caller's $row.
# `pushes_linked` is the same count read from each linked machine's own service log over its fleet-file
# `ssh` string (ADR 0023): one fixed read, any thread, since a linked machine's turn end reaches the
# owner's phone on its own publishing switch (posture.sh mirrors it).

# shellcheck disable=SC2154  # fleet, ledger, doc, thread and slim come from scorecard.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/posture.sh" || sa_tooling "cannot source lib/posture.sh"
qwh=$(sa_week_hours "$fleet") || { printf '%s\n' "$qwh"; exit 2; }
source "$(dirname "${BASH_SOURCE[0]}")/../lib/ssh.sh" || sa_tooling "cannot source lib/ssh.sh"
source "$(dirname "${BASH_SOURCE[0]}")/need-threads.sh" || sa_tooling "cannot source scorecard.d/need-threads.sh"
qweek=$(jq -c .week <<<"$qwh") qhours=$(jq -c .hours <<<"$qwh")
# The away window as {since, until}: the away, ended where a later `back` was typed, or,
# once `back` removed the away, the stretch that back ended; null with neither.
qpost=$(sa_posture_read "$(sa_posture_file "$ledger")") || { printf '%s\n' "$qpost"; exit 2; }
qaway=$(jq -c '(.away // null) as $a | (.back // null) as $b
  | if $a != null then {since: $a.since, until: (if $b != null and $b.at >= $a.since then [$a.until, $b.at] | min else $a.until end)}
    elif $b != null and $b.since != null then {since: $b.since, until: $b.at} else null end' <<<"$qpost")
qsvc=${SA_T3_SERVICE_LOG:-${HOME:-}/.t3/userdata/logs/boot-service.log}

# The pinned thread's turn-end pushes in the service log: an entry opened by a `publishing agent
# activity for thread` line, its `completed` or `failed` phase. The entries carry a time and no date,
# so the date is counted back from the log's last write, one day for each time that runs backwards.
# stdout: "<days back> <seconds after midnight>" per push, none for a log with none.
quiet_pushes() {
  T=$1 awk '
    function clock(l) { return substr(l, 2, 2) * 3600 + substr(l, 5, 2) * 60 + substr(l, 8, 2) }
    /^\[[0-9][0-9]:[0-9][0-9]:[0-9][0-9]\./ {
      s = clock($0)
      if (seen && prev - s >= 43200) day++
      prev = s; seen = 1; open = index($0, "publishing agent activity for thread") > 0; id = ""; ph = ""; cs = s; cd = day; next }
    open && /threadId: / { id = $0; sub(/^[^'\'']*'\''/, "", id); sub(/'\''.*/, "", id) }
    open && /statePhase: / { ph = $0; sub(/^[^'\'']*'\''/, "", ph); sub(/'\''.*/, "", ph) }
    open && /^  }/ { if ((id == ENVIRON["T"] || ENVIRON["T"] == "") && (ph == "completed" || ph == "failed")) { n++; D[n] = cd; S[n] = cs } open = 0 }
    END { for (i = 1; i <= n; i++) print day - D[i], S[i] }' "$2"
}

# push_counts <day> <log mtime, epoch s> <quiet_pushes lines>: {turn_end, off_hours, away} for that day.
push_counts() {
  jq -Rsc --arg day "$1" --argjson m "$2" --argjson week "$qweek" --argjson h "$qhours" --argjson away "$qaway" "$sa_jq_posture"'
    [split("\n")[] | select(length > 0) | split(" ") | map(tonumber) as [$back, $sec] | ($m | p_day(0 - $back)) + $sec
      | select(strftime("%Y-%m-%d") == $day)] as $e
    | {turn_end: ($e | length), off_hours: ([$e[] | select(p_in_work($week; $h) | not)] | length),
       away: ([$e[] | select($away != null and . >= $away.since and . < $away.until)] | length)}' <<<"$3"
}

# linked_logs: $qlinked, {<machine>: {mtime, pushes} | null} for each linked fleet machine (an
# environment id and an `ssh` string; a check-only machine is never read), read once per run with
# one fixed command: the log's mtime, then the log. null for a machine that did not answer.
linked_logs() {
  local m target raw mt
  qlinked='{}'
  [ -f "$fleet" ] || return 0
  while IFS=$'\t' read -r m target; do
    if sa_ssh_target_ok "$target" && raw=$(ssh "${sa_ssh_opts[@]}" "$target" \
        'f=$HOME/.t3/userdata/logs/boot-service.log; stat -c %Y "$f" 2>/dev/null || stat -f %m "$f"; cat "$f"' 2>/dev/null </dev/null) \
        && mt=$(head -n1 <<<"$raw") && [[ $mt =~ ^[0-9]+$ ]]; then
      qlinked=$(jq -c --arg m "$m" --argjson t "$mt" --arg p "$(quiet_pushes '' <(tail -n +2 <<<"$raw"))" '.[$m] = {mtime: $t, pushes: $p}' <<<"$qlinked")
    else qlinked=$(jq -c --arg m "$m" '.[$m] = null' <<<"$qlinked"); fi
  done < <(jq -r '(.machines // {}) | to_entries[] | select((.value | type) == "object" and (.value.environment_id // "") != "" and (.value.ssh | type) == "string" and .value.ssh != "" and .value.check_only != true) | [.key, .value.ssh] | @tsv' "$fleet" 2>/dev/null)
}

card_quiet() {
  local day=$1 pinned out='null' last
  pinned=${thread:-$(jq -r '.own_thread // empty' <<<"$doc")}; pinned=${pinned:-${T3CODE_THREAD_ID:-}}
  if [ -n "$pinned" ] && [ -r "$qsvc" ]; then
    last=$(find "$qsvc" -printf '%T@') || sa_tooling "$qsvc: cannot read"
    # one read of the log, which runs to megabytes, for every day of a backfill
    [ -n "${qpushes+x}" ] || qpushes=$(quiet_pushes "$pinned" "$qsvc")
    out=$(push_counts "$day" "${last%.*}" "$qpushes") || sa_tooling "cannot read the pushes in $qsvc"
  fi
  [ -n "${qlinked+x}" ] || linked_logs
  linked=null
  if [ "$qlinked" != '{}' ]; then
    linked='{}'
    local lm lj
    while IFS= read -r lm; do
      lj=null
      if [ "$(jq -r --arg m "$lm" '.[$m] != null' <<<"$qlinked")" = true ]; then
        lj=$(push_counts "$day" "$(jq -r --arg m "$lm" '.[$m].mtime' <<<"$qlinked")" "$(jq -r --arg m "$lm" '.[$m].pushes' <<<"$qlinked")") \
          || sa_tooling "cannot read the pushes of $lm"
      fi
      linked=$(jq -c --arg m "$lm" --argjson c "$lj" '.[$m] = (if $c == null then null else {turn_end: $c.turn_end, off_hours: $c.off_hours} end)' <<<"$linked")
    done < <(jq -r 'keys[]' <<<"$qlinked")
    linked=$(jq -c '{off_hours: ([.[] | select(. != null) | .off_hours] | if length == 0 then null else add end), machines: .}' <<<"$linked")
  fi
  row=$(jq -c --arg day "$day" --argjson row "$row" --argjson push "$out" --argjson linked "$linked" --argjson week "$qweek" --argjson h "$qhours" --argjson away "$qaway" \
    --argjson thr 60 "$sa_jq_iso$sa_jq_posture$sa_jq_wakes"'
    def r2: if . == null then null else (. * 100 | round) / 100 end;
    def quiet: (p_in_work($week; $h) | not) or ($away != null and . >= $away.since and . < $away.until);
    def rate($n; $min): {hours: ($min / 60 | r2), messages: $n, per_hour: (if $min > 0 then ($n / ($min / 60) | r2) else null end)};
    def owner: select(.u and .skip != true and .text != null) | . as $e | (.text | sub("^\\s+"; "")) as $t
      | select(($t | length) > 0 and ($t | boiler | not) and ($t | cause({}; $e.origin) == "owner")) | .ts | iso_s;
    . as $slim | ($day | strptime("%Y-%m-%d") | mktime) as $d0 | ($d0 + 86400) as $d1
    | ([$slim[] | .ts | strings | iso_s] | max) as $end
    | ([$slim[] | owner] | sort) as $own
    | ([$slim[] | select(.u | not) | .ts as $ts | .texts[]? | select(length > 0) | $ts | iso_s]) as $msgs
    | [range(0; $own | length) | [$own[.], ($own[. + 1] // $end)]
        | select(.[1] - .[0] >= $thr * 60) | [([.[0], $d0] | max), ([.[1], $d1] | min)] | select(.[1] > .[0])] as $gaps
    | [$gaps[] | [range(.[0]; .[1]; 60)][]] as $mins
    | [$gaps[] as $g | $msgs[] | select(. >= $g[0] and . < $g[1])] as $in
    | rate($in | length; $mins | length) as $all
    | rate([$in[] | select(quiet)] | length; [$mins[] | select(quiet)] | length) as $q
    | $row | .messages.per_hour_not_typing = {threshold_minutes: $thr, all: $all, quiet: $q,
        quiet_share: (if $all.messages > 0 then $q.messages / $all.messages | r2 else null end)}
      | .pushes = $push | .pushes_linked = $linked' <<<"$slim") || sa_tooling "cannot add the absence numbers for $day"
  card_need_threads "$day"
}
