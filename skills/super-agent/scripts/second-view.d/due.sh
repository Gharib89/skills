# The `due` arm of `second-view`, sourced by it: which settled design tasks get a second view.
# It reads the caller's $usage, $ledger, $fleet, $quota, $table and the helpers `second-view.sh`
# defines.

# shellcheck disable=SC2154  # usage, ledger, fleet, quota, table and doc come from second-view.sh and _lib.sh

# sv_due: the verdict on the codex reader's quota is one answer for every document, since it is the
# quota's, not the document's; each document not yet in the table is then due or skipped on it.
sv_due() {
  local tbl verdict cands line k task r br num n_due='[]' n_skip='[]' at
  [ -n "$fleet" ] && [ -n "$quota" ] || sa_tooling "$usage"
  sa_quota_file "$quota"
  sa_read "$ledger"
  tbl=$(sv_table)
  verdict=$(jq -c --argjson now "$(sa_now_s)" "$sa_quota_jq"'(.floors // {}) as $fl
    | first([.providers | to_entries[] | select((.value.driver // .key) == "codex")][], null) as $c
    | if $c == null then {ok: false, reason: "no codex instance"}
      elif $c.value.status != "available" or $c.value.auth == "failed" then {ok: false, reason: "codex unavailable"}
      else ($c.value | limit_state($fl; $now)) as $s
        | if $s.hit != null then {ok: false, reason: "under the \($s.hit) floor"}
          elif $s.pace.pace != "ahead" then {ok: false, reason: "behind pace"} else {ok: true} end end' "$quota") && [ -n "$verdict" ] || sa_tooling "$quota: cannot judge the codex reader"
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
    jq -e --arg k "$k" "$sa_jq_norm"'any(.[]; (.key // "" | norm_repo) == ($k | norm_repo))' <<<"$tbl" >/dev/null && continue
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
