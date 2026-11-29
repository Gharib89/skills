# The `run` arm of `second-view`, sourced by it: the readers, the merge and the comment. It
# reads the caller's flags and the helpers `second-view.sh` defines.

# shellcheck disable=SC2154  # the flags, usage, state, table, sv_jq and doc come from second-view.sh and _lib.sh
sd=$(dirname "${BASH_SOURCE[0]}")/..
source "$(dirname "${BASH_SOURCE[0]}")/render.sh"

# sv_pick <driver> <ahead: true|false>: the quota read's instance of that driver that is available,
# signed in and over its floors (and, with ahead, ahead of its weekly pace), the one with the most
# of its week left; nothing when none passes. The test `due` applies to the codex reader.
sv_pick() {
  jq -r --arg d "$1" --argjson ahead "$2" --argjson now "$(sa_now_s)" "$sa_quota_jq"'(.floors // {}) as $fl
    | [.providers | to_entries[] | select((.value.driver // .key) == $d) | .value as $p | ($p | limit_state($fl; $now)) as $s
      | select($p.status == "available" and $p.auth != "failed" and $s.hit == null and (($ahead | not) or $s.pace.pace == "ahead"))
      | {id: .key, left: ($s.weekly.remaining // -1)}] | sort_by(-.left) | (.[0].id // empty)' "$quota"
}

# sv_fail <reason>: record a failed view, keep its files and exit 1.
sv_fail() {
  local dir
  dir=$state/second-views/failed-$(date -u -d "@$(sa_now_s)" +%Y%m%dT%H%M%SZ)-$$
  [ ! -d "$work" ] || mv "$work" "$dir"
  sv_append "$(jq -cn --arg at "$(sv_at)" --arg k "$key" --arg r "$1" '{at: $at, event: "failed", key: $k, reason: $r}')"
  sa_fail "$1 (files kept in $dir)"
}

# sv_read <i>: reader i's text-job, its answer in $work/<letter>.json and its exit in <letter>.rc.
sv_read() {
  local L=${letters:$1:1} a
  a=(--driver "${rdrv[$1]}" --repo "$repo" --task "$(cat "$work/input.txt")" --timeout 900 --allow git)
  [ -z "${rmodel[$1]}" ] || a+=(--model "${rmodel[$1]}")
  [ -z "${reff[$1]}" ] || a+=(--effort "${reff[$1]}")
  # read-checked: the fleet is validated before the readers start; a miss only leaves the account unnamed
  if [ -n "${rinst[$1]}" ] && jq -e --arg i "${rinst[$1]}" '.providers[$i] | type == "object"' "$fleet" >/dev/null 2>&1; then a+=(--instance "${rinst[$1]}" --fleet "$fleet"); fi
  bash "$sd/text-job.sh" "${a[@]}" > "$work/$L.json" 2> "$work/$L.err" </dev/null
  echo $? > "$work/$L.rc"
}

# sv_points <i>: reader i's points as [{id, text}] in $work/<letter>.points, and whether it survived
# (rok[i]) with the reason it did not (rr[i]): its first 7 numbered lines, none being a failed read.
sv_points() {
  local L=${letters:$1:1} rc err
  rc=$(cat "$work/$L.rc" 2>/dev/null) || rc=1
  jq -c --arg L "$L" '(.response // "") | split("\n") | map(select(test("^\\s*[0-9]+[.)]\\s+"))) | .[:7]
    | to_entries | map({id: "\($L)\(.key + 1)", text: (.value | sub("^\\s*[0-9]+[.)]\\s+"; "") | sub("\\s+$"; ""))})' "$work/$L.json" > "$work/$L.points" 2>/dev/null
  [ -s "$work/$L.points" ] || echo '[]' > "$work/$L.points"
  rok[$1]=false
  if [ "$rc" -ne 0 ]; then
    err=$(jq -r '.error // empty' "$work/$L.json" 2>/dev/null)
    rr[$1]="$(sv_vendor "${rdrv[$1]}") read failed: ${err:-exit $rc}"
  elif [ "$(jq length "$work/$L.points")" -eq 0 ]; then rr[$1]="$(sv_vendor "${rdrv[$1]}") read had no numbered points"
  else rok[$1]=true; fi
}

# sv_spent <instance>...: the weekly points each instance's quota lost over the run, null with no read after.
sv_spent() {
  local after
  after=$(bash "$sd/quota.sh" --fleet "$fleet" 2>/dev/null </dev/null) || after=''
  jq -nc --argjson ids "$(printf '%s\n' "$@" | jq -R . | jq -cs 'map(select(. != ""))')" --slurpfile b "$quota" --argjson a "${after:-null}" "$sa_quota_jq"'
    def rem($q; $i): ($q.providers[$i]? // null) | if . == null then null else weekly_bucket.remaining end;
    [$ids[] as $i | {key: $i, value: (rem($b[0]; $i) as $x | rem($a; $i) as $y | if $x == null or $y == null then null else (($x - $y) * 100 | round) end)}] | from_entries'
}

sv_run() {
  local size tbl i L n a_inst b_inst drow m merged reason one='' msg mrc r num posted where trial_flag spent sec readers_json ids texts_json
  [ -n "$doc_file" ] && [ -n "$label" ] && [ -n "$brief" ] && [ -n "$key" ] && [ -n "$repo" ] && [ -n "$fleet" ] && [ -n "$quota" ] || sa_tooling "$usage"
  [ -f "$doc_file" ] || sa_tooling "$doc_file: no such file"
  size=$(wc -c < "$doc_file") || sa_tooling "cannot read $doc_file"
  [ "$size" -le 100000 ] || sa_tooling "$doc_file is $size bytes, over the 100000 one reader argument carries"
  sa_quota_file "$quota"
  jq -e '.routes.design | type == "array"' "$fleet" >/dev/null 2>&1 || sa_tooling "$fleet: no routes.design row"
  tbl=$(sv_table)
  if [ "$routed" = route ] && jq -e --arg k "$key" "$sa_jq_norm"'any(.[]; (.key // "" | norm_repo) == ($k | norm_repo))' <<<"$tbl" >/dev/null; then
    sa_tooling "$key already has a line in the trial table: a second view of it is the owner's to ask for"
  fi
  letters=ABC rdrv=() rinst=() rmodel=() reff=() rok=() rr=()
  a_inst=$(sv_pick claude false)
  [ -n "$a_inst" ] || sa_fail "no claude reader"
  drow=$(jq -c '[.routes.design[] | select(.driver == "claude")][0] // {}' "$fleet")
  rdrv[0]=claude rinst[0]=$a_inst rmodel[0]=$(jq -r '.model // empty' <<<"$drow") reff[0]=$(jq -r '.effort // empty' <<<"$drow")
  b_inst=$(sv_pick codex true)
  if [ -n "$b_inst" ]; then
    drow=$(jq -c '[.routes.design[] | select(.driver == "codex")][0] // {}' "$fleet")
    rdrv[1]=codex rinst[1]=$b_inst rmodel[1]=$(jq -r '.model // empty' <<<"$drow") reff[1]=$(jq -r '.effort // empty' <<<"$drow")
  else
    rdrv[1]=grok rinst[1]=$(jq -r '[.providers | to_entries[] | select((.value.driver // .key) == "grok") | .key][0] // empty' "$quota") rmodel[1]='' reff[1]=''
  fi
  if [ -n "$third" ]; then
    jq -e --arg i "$third" '.providers[$i] | type == "object"' "$quota" >/dev/null || sa_tooling "$third: not an instance in the quota read"
    rdrv[2]=$(jq -r --arg i "$third" '.providers[$i].driver // $i' "$quota") rinst[2]=$third rmodel[2]='' reff[2]=''
  fi
  n=$(jq -r '[.[] | select(.event == "view")] | length + 1' <<<"$tbl") || sa_tooling "$table: cannot count the views"
  while [ -e "$state/second-views/$n" ]; do n=$((n + 1)); done
  work=$state/second-views/$n
  mkdir -p "$work" || sa_tooling "cannot create $work"
  m=$(cat "$sd/second-view.d/$brief.md") || sa_tooling "cannot read the $brief brief"
  { printf '%s\n\nDocument: %s\n' "$m" "$label"; cat "$doc_file"; } > "$work/input.txt"
  for i in "${!rdrv[@]}"; do sv_read "$i" & done
  wait
  for i in "${!rdrv[@]}"; do sv_points "$i"; done
  if [ "${rok[1]}" != true ] && [ "${rdrv[1]}" = codex ]; then
    r=$(jq -r '[.providers | to_entries[] | select((.value.driver // .key) == "grok") | .key][0] // empty' "$quota")
    msg=${rr[1]}; rdrv[1]=grok rinst[1]=$r rmodel[1]='' reff[1]=''
    sv_read 1; sv_points 1
    [ "${rok[1]}" = true ] || rr[1]="$msg; ${rr[1]}"
  fi
  ids='[]' texts_json='{}' readers_json='{}'
  echo '{}' > "$work/raws.json"; echo '{}' > "$work/vendors.json"
  for i in "${!rdrv[@]}"; do
    L=${letters:$i:1}
    [ "${rok[$i]}" = true ] || { one="${one:+$one; }${rr[$i]}"; continue; }
    ids=$(jq -c --slurpfile p "$work/$L.points" '. + [$p[0][].id]' <<<"$ids")
    texts_json=$(jq -c --slurpfile p "$work/$L.points" '. + ($p[0] | map({(.id): .text}) | add)' <<<"$texts_json")
    readers_json=$(jq -c --arg L "$L" --arg v "$(sv_vendor "${rdrv[$i]}")" --arg i "${rinst[$i]}" --arg m "${rmodel[$i]}" '.[$L] = {vendor: $v, instance: (if $i == "" then null else $i end), model: (if $m == "" then null else $m end)}' <<<"$readers_json")
    jq -c --arg L "$L" --arg v "$(sv_vendor "${rdrv[$i]}")" '.[$L] = $v' "$work/vendors.json" > "$work/vendors.new" && mv "$work/vendors.new" "$work/vendors.json"
    jq -c --arg L "$L" --rawfile t <(jq -r '.response' "$work/$L.json") '.[$L] = ($t | sub("\\s+$"; ""))' "$work/raws.json" > "$work/raws.new" && mv "$work/raws.new" "$work/raws.json"
  done
  printf '%s\n' "$texts_json" > "$work/texts.json"
  case $(jq -r length <<<"$readers_json") in
    0) sv_fail "no read survived: $one" ;;
    1)
      L=$(jq -r 'keys[0]' <<<"$readers_json")
      sec=$(jq -cn --arg L "$L" --argjson ids "$ids" '{points: ({shared: 0, only_A: 0, only_B: 0, disagree: 0} + {("only_" + $L): ($ids | length)}), ids: ($ids | map({(.): ("only_" + $L)}) | add)}')
      sv_render null "$one" ;;
    *)
      for i in "${!rdrv[@]}"; do
        [ "${rok[$i]}" = true ] || continue
        L=${letters:$i:1}
        { printf '\nRead %s:\n' "$L"; jq -r '.[] | "\(.id). \(.text)"' "$work/$L.points"; } >> "$work/merge-input.txt"
      done
      m=$(cat "$sd/second-view.d/merge.md") || sa_tooling "cannot read the merge brief"
      { printf '%s\n' "$m"; cat "$work/merge-input.txt"; } > "$work/merge-task.txt"
      m=$(bash "$sd/route.sh" --job text --fleet "$fleet" --quota "$quota") || sv_fail "the merge could not be routed"
      [ -n "$(jq -r '.instance_id // empty' <<<"$m")" ] || sv_fail "no instance can run the merge: $(jq -r '.reason // "no candidate"' <<<"$m")"
      a=(--driver "$(jq -r .driver <<<"$m")" --repo "$repo" --task "$(cat "$work/merge-task.txt")" --instance "$(jq -r .instance_id <<<"$m")" --fleet "$fleet")
      [ -z "$(jq -r '.model // empty' <<<"$m")" ] || a+=(--model "$(jq -r .model <<<"$m")")
      [ -z "$(jq -r '.effort // empty' <<<"$m")" ] || a+=(--effort "$(jq -r .effort <<<"$m")")
      bash "$sd/text-job.sh" "${a[@]}" > "$work/merge.json" 2> "$work/merge.err" </dev/null; mrc=$?
      if [ "$mrc" -ne 0 ]; then r=$(jq -r '.error // empty' "$work/merge.json" 2>/dev/null); sv_fail "the merge failed: ${r:-exit $mrc}"; fi
      merged=$(jq -r '.response // ""' "$work/merge.json")
      case $merged in *'{'*'}'*) merged="{${merged#*\{}"; merged="${merged%\}*}}" ;; *) sv_fail "the merge answer has the wrong shape" ;; esac
      printf '%s\n' "$merged" > "$work/merge-answer.json"
      jq -e . "$work/merge-answer.json" >/dev/null 2>&1 || sv_fail "the merge answer has the wrong shape"
      reason=$(sv_merge_reason "$merged" "$ids") || sv_fail "the merge answer could not be checked"
      [ -z "$reason" ] || sv_fail "the merge answer failed its check: $reason"
      sec=$(sv_sections "$merged")
      one=''
      sv_render "$merged" '' ;;
  esac
  if [ -n "$on" ]; then
    r=${on%%#*} num=${on##*#}
    posted=$(gh api -X POST "repos/$r/issues/$num/comments" -F "body=@$work/comparison.md" </dev/null) || sv_fail "the comment was not posted on $on"
    where=$(jq -r '.html_url // empty' <<<"$posted") && [ -n "$where" ] || sv_fail "the comment on $on answered no html_url"
  else where=$work/comparison.md; fi
  spent=$(sv_spent "${rinst[@]}") || spent='{}'
  trial_flag=false
  [ -n "$one" ] || [ "$(jq -r length <<<"$readers_json")" -ne 2 ] || trial_flag=$(jq -r --argjson now "$(sa_now_s)" "$sv_jq"'trial_ended($now) | not' <<<"$tbl")
  m=$(jq -cn --arg at "$(sv_at)" --argjson n "$n" --arg k "$key" --arg l "$label" --argjson t "$trial_flag" --arg one "$one" --arg w "$where" \
    --argjson r "$readers_json" --argjson s "$sec" --argjson sp "$spent" \
    '{at: $at, event: "view", view: $n, key: $k, label: $l, trial: $t, one_view: (if $one == "" then null else $one end), where: $w, readers: $r, points: $s.points, ids: $s.ids, spent: $sp}')
  sv_append "$m"
  bash "$sd/ledger.sh" --ledger "$ledger" add --task "second-view-$n" --job design --routed "$routed" \
    --result "Second view on $label: $(jq -r '.points | add' <<<"$m") points $where" >/dev/null || sa_fail "view $n is posted and recorded, but the ledger entry failed"
  jq -c '{view, key, where, one_view, points, trial}' <<<"$m"
}
