# The `due` arm of `second-view`, sourced by it: which settled design tasks get a second view.
# It reads the caller's $usage, $ledger, $fleet, $quota, $table and the helpers `second-view.sh`
# defines.

# shellcheck disable=SC2154  # usage, ledger, fleet, quota, table and doc come from second-view.sh and _lib.sh

# sv_due: the verdict on the readers' quota is one answer for every document, since it is the
# quota's, not the document's; each document not yet in the table is then due or skipped on it.
# It is `run`'s own test: a codex instance `sv_pick` takes and a claude instance over its floors.
sv_due() {
  local tbl verdict claude_id cands line k task r br num n_due='[]' n_skip='[]' at
  [ -n "$fleet" ] && [ -n "$quota" ] || sa_tooling "$usage"
  sa_quota_file "$quota"
  sa_read "$ledger"
  tbl=$(sv_table)
  verdict=$(sv_pick codex true) && [ -n "$verdict" ] || sa_tooling "$quota: cannot judge the codex reader"
  # read-checked: $verdict is sv_pick's answer, checked non-empty above
  if jq -e '.id' <<<"$verdict" >/dev/null; then
    claude_id=$(sv_id claude false) || sa_tooling "$quota: cannot judge the claude reader"
    if [ -n "$claude_id" ]; then verdict='{"ok":true}'; else verdict='{"ok":false,"reason":"no claude reader"}'; fi
  else verdict=$(jq -c '{ok: false, reason}' <<<"$verdict"); fi
  cands=$(jq -c '
    def link: .result | gsub("^\\s+|\\s+$"; "") | split("\\s+"; null) | last;
    .entries[] | select(.kind == "task" and .stage == "settled" and .job == "design" and ((.headless // false) | not) and (.result | type) == "string")
    | link as $l | select((.result | test("\\b(spec|adr)\\b"; "i")) or ($l | test("/adr/")))
    | (.branch // "") as $b
    | first($l | capture("^https://github\\.com/(?<r>[^/]+/[^/]+)/(?:issues|pull)/(?<n>[0-9]+)"), null) as $i
    | first($l | capture("^https://github\\.com/(?<r>[^/]+/[^/]+)/blob/(?<p>.+)$"), null) as $bl
    | (if $bl == null then null else (if $b != "" and ($bl.p | startswith($b + "/")) then $b else ($bl.p | split("/")[0]) end) end) as $br
    | {task: .key, link: $l, label: (.result | sub("\\s*\\S+\\s*$"; "")), repo: ($bl.r // null), branch: $br,
       key: (if $i != null then "\($i.r)#\($i.n)" elif $bl != null then "\($bl.r):\($bl.p | ltrimstr($br + "/"))" else $l end),
       on: (if $i != null then "\($i.r)#\($i.n)" else null end)}' <<<"$doc") || sa_tooling "$ledger: cannot read the settled tasks"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    k=$(jq -r .key <<<"$line"); task=$(jq -r .task <<<"$line")
    sv_held "$k" "$tbl" && continue
    # read-checked: $verdict is the jq answer above, checked non-empty
    if jq -e .ok <<<"$verdict" >/dev/null; then
      r=$(jq -r '.repo // empty' <<<"$line"); br=$(jq -r '.branch // empty' <<<"$line")
      if [ -n "$r" ] && [ -n "$br" ]; then
        num=$(gh api "repos/$r/pulls?head=$(sa_uri "${r%%/*}:$br")&state=all" </dev/null) || sa_tooling "cannot read the pull requests of $r for head $br"
        num=$(jq -r '.[0].number // empty' <<<"$num") || sa_tooling "cannot read the pull requests of $r for head $br"
        [ -z "$num" ] || line=$(jq -c --arg o "$r#$num" '.on = $o' <<<"$line")
      fi
      n_due=$(jq -c --argjson l "$line" '. + [$l | {task, key, link, on, label: (if .label == "" then .key else .label end)}]' <<<"$n_due")
    else
      at=$(sv_at)
      sv_append "$(jq -cn --arg at "$at" --arg k "$k" --arg t "$task" --argjson v "$verdict" '{at: $at, event: "skipped", key: $k, task: $t, reason: $v.reason}')"
      n_skip=$(jq -c --arg k "$k" --arg t "$task" --argjson v "$verdict" '. + [{task: $t, key: $k, reason: $v.reason}]' <<<"$n_skip")
    fi
  done < <(jq -c . <<<"$cands")
  jq -cn --argjson d "$n_due" --argjson s "$n_skip" '{due: $d, skipped: $s}'
}
