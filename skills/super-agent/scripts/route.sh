#!/usr/bin/env bash
# Pick the instance, model and effort a job launches on, from the fleet file's
# routes table and `quota`'s answer. The table holds every model id: this script
# holds none, and no ladder.
#
#   route --job <code|triage|research|review|text|design> [--size <XS|S|M|L|XL>] [--raise <n>]
#         [--instance <id>] [--model <id>] [--owner-go] --fleet <file> --quota <file>
#
# A job kind's row (`routes.<kind>`, `routes.code.<size>` for code, which alone
# takes --size and --raise) is an ordered list of {driver, model, effort}. An
# entry's candidates are the quota read's instances of its driver (`.driver //
# key`) whose driver `quota` reads (claude, codex, agy, pi: `sa_quota_jq`); any
# other, such as cursor, grok or antigravity, launches only when named with --instance.
# A candidate is skipped when the fleet file's provider entry for it holds
# `route: false` (the owner keeps it out of route's picks; --instance still names
# it, and --owner-go does not lift it), when the fleet file holds a non-empty
# `providers` that lacks its id (`not in the fleet file's providers`: a stale quota
# read still listing a removed instance; --instance is refused the same way), when its auth failed, the
# weekly bucket its model draws from is at 0 or under the weekly reserve
# (`floors.weekly_reserve`, default 0.05; 0 when that bucket resets within 3600 s),
# or its 5 hour bucket (the one with the least left, as `review-check` reads it), on
# any driver that reads one, is under `floors.five_hour` (default 0.1). The floors
# are per instance: a provider entry's own `floors` beat the quota file's top-level
# ones (`inst_floors` in lib/limit.sh, which `review-check` reads too). --owner-go lets the floor and reserve skips through only when no candidate
# passes them (`owner_go` true when the pick needed it).
# The bucket a model draws from: on claude the weekly `week-<family>` (the model
# id's second dash word) else `week`; on codex `week`; on agy and pi the weekly
# bucket whose `group` starts with the model's family (its first dash word past
# any `provider/`); else none. Pace: with `left` the share of the week still to
# run until that bucket's `resets_at` (`SA_NOW` pins the clock), a candidate is
# behind when its remaining is under `left`, ahead otherwise, and on pace with no
# bucket or no reset; its margin is remaining minus left (0 on pace).
# The pick walks the row in order: the first entry with a passing candidate wins
# (two instances of one driver: the larger remaining times `weekly_weight`, an
# unread bucket last, then the instance id), unless that candidate is behind
# while a later entry has one ahead: then the first such wins and `fallback` says
# why, as it does whenever the pick is not the row's first entry. `text` ignores
# the order: the largest margin wins, ties to the earlier entry.
# --raise climbs the distinct code rows in size order from the size's row. `ask`
# is true when the raised rung's pick is behind, none of its candidates is
# ahead and the size's rung can launch; `tier` is then the size's rung, to
# launch meanwhile. When either rung has no candidate the other launches,
# unasked, its `reason` naming the skips.
# --instance restricts the candidates to that instance, any driver: its model is
# --model, else its driver's first entry in the row, else null (its own default).
# --model alone replaces the model of each entry on a driver serving it: one a
# table entry is on whose model shares its first word (`claude`, `gpt`), any
# driver when no entry does. No candidate is `instance_id` null with
# `reason` naming each skip, for the caller to ask the owner.
#
# stdout: {job, size, raise, default, wanted, tier, ask, reason, fallback, bucket, pace,
#         instance_id, driver, model, options, wanted_model, wanted_options,
#         wanted_instance_id, wanted_fallback, owner_go}:
#         `default`, `wanted` and `tier` each {model, effort}: the size's rung, the
#         raised rung and what to launch now (a kind other than code: all three the
#         pick; a rung with no pick: its row's first entry); `size` and `raise` null
#         outside code; `bucket` the pick's {provider, id, remaining, resets_at} or
#         null; `pace` `ahead`, `behind`, `on` or null with no pick; `fallback` one
#         line or null; `model` and `options` what to send T3 for `tier`
#         (`options` claude [{id: effort}], codex [{id: reasoningEffort}], pi
#         [{id: thinking}], null for a null effort or another driver),
#         `wanted_model`, `wanted_options`, `wanted_instance_id` and
#         `wanted_fallback` the same for `wanted`, what an owner's yes to `ask`
#         launches on
# exit: 0 a route, no candidate included · 2 usage, a --quota file that is missing,
#       not JSON or of the wrong shape (providers an object, every bucket's
#       remaining a number), or a --fleet file that is missing, not JSON, of the
#       wrong shape (providers an object, every provider's route, where set, true or false),
#       or has no routes table, a stale one, or no row for the job
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }

usage='usage: route --job <code|triage|research|review|text|design> [--size <XS|S|M|L|XL>] [--raise <n>] [--instance <id>] [--model <id>] [--owner-go] --fleet <file> --quota <file>'
sa_help "$usage" "$@"
job='' size='' raise='' quota='' fleet='' named='' model='' go=false
while [ $# -gt 0 ]; do
  case $1 in
    --job) sa_flag_value "$usage" "${2:-}"; job=$2; shift 2 ;;
    --size) sa_flag_value "$usage" "${2:-}"; size=$2; shift 2 ;;
    --raise) sa_flag_value "$usage" "${2:-}"; case $2 in *[!0-9]*) sa_tooling "$usage" ;; esac; raise=$2; shift 2 ;;
    --instance) sa_flag_value "$usage" "${2:-}"; named=$2; shift 2 ;;
    --model) sa_flag_value "$usage" "${2:-}"; model=$2; shift 2 ;;
    --owner-go) go=true; shift ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2; shift 2 ;;
    --quota) sa_flag_value "$usage" "${2:-}"; quota=$2; shift 2 ;;
    *) sa_tooling "$usage" ;;
  esac
done
[ -n "$quota" ] && [ -n "$fleet" ] || sa_tooling "$usage"
sa_job_ok "$job" || sa_tooling "$usage"
if [ "$job" = code ]; then
  case $size in XS|S|M|L|XL) ;; *) sa_tooling "$usage" ;; esac
else
  [ -z "$size$raise" ] || sa_tooling "$usage"
fi
[ -f "$quota" ] || sa_tooling "$quota: no such file"
jq -e . "$quota" >/dev/null 2>&1 || sa_tooling "$quota: not JSON"
# A wrong shape would route silently (a string sorts above any number in jq, so a
# low bucket would read as full and a raise would go out unasked), so refuse by name.
jq -e '(.providers | type) == "object"' "$quota" >/dev/null || sa_tooling "$quota: providers must be an object"
jq -e '[.providers[]? | .buckets[]? | .remaining | type] | all(. == "number")' "$quota" >/dev/null \
  || sa_tooling "$quota: every bucket's remaining must be a number"
jq -e '[.providers[]? | .weekly_weight // 1 | type == "number" and . > 0] | all' "$quota" >/dev/null \
  || sa_tooling "$quota: every weekly_weight must be a number above 0"
jq -e "$sa_quota_jq"'[.floors[]?, (.providers[]? | .floors[]?)] | all(is_fraction)' "$quota" >/dev/null \
  || sa_tooling "$quota: every floor must be a fraction 0 to 1"
[ -f "$fleet" ] || sa_tooling "$fleet: no such file, run setup"
jq -e . "$fleet" >/dev/null 2>&1 || sa_tooling "$fleet: not JSON"
jq -e '(.providers // {} | type) == "object"' "$fleet" >/dev/null || sa_tooling "$fleet: providers must be an object"
jq -e '[.providers // {} | .[] | objects | select(has("route")) | .route | type] | all(. == "boolean")' "$fleet" >/dev/null \
  || sa_tooling "$fleet: every provider's route must be true or false"
err=$(jq -r --arg j "$job" '
  def row_ok: type == "array" and length > 0 and all(.[]; type == "object" and (.driver | type) == "string");
  .routes as $r
  | if $r == null then "no routes table: run setup"
    elif ($r | type) != "object" or $r.schema != 1 then "stale routes table (schema \($r.schema? // "none"), want 1): run setup"
    elif $j == "code" then first(("XS", "S", "M", "L", "XL") | select(($r.code[.]? // null) | row_ok | not) | "routes table has no code \(.) row: run setup") // empty
    elif ($r[$j] | row_ok | not) then "routes table has no \($j) row: run setup"
    else empty end' "$fleet")
[ -z "$err" ] || sa_tooling "$fleet: $err"

jq -c --arg job "$job" --arg size "$size" --argjson raise "${raise:-0}" --arg named "$named" --arg model "$model" \
  --argjson go "$go" --argjson now "$(sa_now_s)" --argjson routes "$(jq -c .routes "$fleet")" \
  --argjson off "$(jq -c "$sa_jq_route_off"'route_off' "$fleet")" \
  --argjson keys "$(jq -c '.providers // {} | keys | if length == 0 then null else . end' "$fleet")" "$sa_quota_jq"'
  (.floors // {}) as $fl
  | [.providers | to_entries[] | {id: .key, driver: (.value.driver // .key), q: .value}] as $insts
  | def family($d; $m): ($m // "" | sub("^.*/"; "") | split("-")) as $t | if $d == "claude" then $t[1] else $t[0] end;
    def bucket($i; $m):
      [$i.q.buckets[]? | select(.window == "weekly")] as $w | family($i.driver; $m) as $fam
      | if $i.driver == "claude" then first($w[] | select($fam != null and (.id | startswith("week-\($fam)")))) // first($w[] | select(.id == "week")) // null
        elif $i.driver == "codex" then first($w[] | select(.id == "week")) // null
        elif $i.driver == "agy" or $i.driver == "pi" then first($w[] | select($fam != null and ((.group // "") | split(" ")[0] | test("^\($fam)$"; "i")))) // null
        else null end;
    # A claude model bucket (`week-sonnet`) sits inside the all-models `week`, which
    # bounds every model, so both are checked for 0 and the reserve; pace reads the model bucket.
    def skip($c):
      ($c.i.q | inst_floors($fl)) as $f
      | ([$c.bucket] + (if $c.i.driver == "claude" then [first($c.i.q.buckets[]? | select(.window == "weekly" and .id == "week"))] else [] end)
        | map(select(. != null) | . + {r: week_reserve(.; $f; $now)})) as $bs
      | ($c.i.q | five_bucket) as $s
      | if $keys != null and ($c.i.id | IN($keys[]) | not) then "not in the fleet file\u0027s providers"
        elif $named == "" and ($c.i.id | IN($off[])) then "route false"
        elif $c.i.q.auth == "failed" then "auth failed"
        elif any($bs[]; .remaining == 0) then "weekly at 0"
        elif any($bs[]; .remaining < .r) then "weekly under the weekly reserve \(first($bs[] | select(.remaining < .r)) | .r)"
        elif $s != null and $s.remaining < $f.five_hour then "5 hour bucket under the 5 hour floor \($f.five_hour)"
        else null end;
    def cands($row):
      (if $named != "" then
         [$insts[] | select(.id == $named) | . as $i
           | {i: $i, ei: 0, e: (first($row[] | select(.driver == $i.driver)) // {driver: $i.driver, model: null, effort: null})}]
       else
         # --model alone stays on the drivers serving it: those of a table entry whose model shares its first word
         def word($m): $m // "" | sub("^.*/"; "") | split("-")[0];
         ([$routes | .. | objects | select(has("driver") and word(.model) == word($model)) | .driver] | unique
          | if $model == "" or length == 0 then null else . end) as $srv
         | [$row | to_entries[] | .key as $k | .value as $e | select($srv == null or ($e.driver | IN($srv[])))
               | $insts[] | select(.driver == $e.driver and (.driver | quota_read)) | {i: ., ei: $k, e: $e}] end)
      # --model applies before the bucket, so its own quota floors and pace judge it
      | map((if $model != "" then .e.model = $model else . end)
            | . + {bucket: bucket(.i; .e.model)} | . + pace(.bucket; $now) | . + {skip: skip(.)});
    def choose($row):
      cands($row) as $all
      | ($go and ([$all[] | select(.skip == null)] | length) == 0) as $past
      | [$all[] | if $past and (.skip // "" | test("floor|reserve")) then .skip = null | .went = true else . end] as $c
      | ([$c[] | select(.skip == null)]
         # within an entry, pace first: headroom only breaks a tie between instances on the same side of it
         | sort_by([.ei, (if .pace == "behind" then 1 else 0 end), (if .bucket == null then 1 else 0 end), -((.bucket.remaining // 0) * (.i.q.weekly_weight // 1)), .i.id])) as $ok
      | (if $job == "text" then ($ok | to_entries | sort_by([-.value.margin, .key]) | .[0].value)
         else $ok[0] as $f
           | if $f.pace == "behind" then first($ok[] | select(.ei > $f.ei and .pace == "ahead")) // $f else $f end end) as $p
      | {row: $row, all: $c, ok: $ok, pick: $p, past: $past,
         fallback: (if $p == null or $p.ei == 0 then null
           elif $job == "text" then "\($p.i.id) furthest ahead of pace"
           else (first($ok[] | select(.ei == 0)) // null) as $f0
             | if $f0 != null then "\($f0.i.id) behind pace: \($p.i.id) ahead"
               else "\($row[0].driver): " + ([$c[] | select(.ei == 0) | "\(.i.id) \(.skip)"] | if length == 0 then "no instance in the quota read" else join(", ") end) end end)};
    def sel($ch): ($ch.pick.e // $ch.row[0]) | {model: (if $model != "" then $model else .model end), effort};
    def model($ch): if $ch.pick == null then null else sel($ch).model end;
    def options($ch):
      ({claude: "effort", codex: "reasoningEffort", pi: "thinking"}[$ch.pick.i.driver // ""]) as $k
      | if $k == null or $ch.pick.e.effort == null then null else [{id: $k, value: $ch.pick.e.effort}] end;
  (if $job == "code" then reduce $routes.code[("XS", "S", "M", "L", "XL")] as $r ([]; if any(.[]; . == $r) then . else . + [$r] end)
   else [$routes[$job]] end) as $rungs
  | (if $job == "code" then first(range($rungs | length) as $k | select($rungs[$k] == $routes.code[$size]) | $k) else 0 end) as $d
  | ([$d + $raise, ($rungs | length) - 1] | min) as $w
  | choose($rungs[$d]) as $dc | choose($rungs[$w]) as $wc
  | ($w > $d and $dc.pick != null and $wc.pick.pace == "behind" and ([$wc.ok[] | select(.pace == "ahead")] | length) == 0) as $ask
  | ($w > $d and $wc.pick == null and $dc.pick != null) as $nowant
  | (if $ask or $nowant then $dc else $wc end) as $tc
  | ([$tc.all[] | select(.skip != null and (.skip | test("floor|reserve"))) | "\(.i.id) \(.skip)"] | unique | join(", ")) as $floored
  | {job: $job, size: (if $job == "code" then $size else null end), raise: (if $job == "code" then $raise else null end),
     default: sel($dc), wanted: sel($wc), tier: sel($tc), ask: $ask,
     reason: ((if $tc.pick == null then
         "no instance can launch: " + (if $named != "" and ($tc.all | length) == 0 then "\($named) is not an instance in the quota read"
           elif ($tc.all | length) == 0 then "no instance of " + ([$tc.row[].driver] | unique | join(", ")) + " in the quota read"
           else [$tc.all[] | "\(.i.id) \(.skip)"] | unique | join(", ") end)
       elif $named != "" then "owner named the instance"
       elif $ask then "the raised rung is behind pace and none of its instances is ahead: the owner decides the raise"
       elif $w > $d and $dc.pick == null then "the size'"'"'s rung has no instance that can launch (" + ([$dc.all[] | "\(.i.id) \(.skip)"] | unique | join(", ")) + "): the raised rung launches"
       elif $nowant then "the raised rung has no instance that can launch (" + ([$wc.all[] | "\(.i.id) \(.skip)"] | unique | join(", ")) + "): the size'"'"'s rung launches"
       elif $tc.fallback != null then "fallback: \($tc.fallback)"
       else "the row'"'"'s first entry" end)
       + (if $tc.pick != null and $floored != "" then (if $tc.past then " (owner go past: \($floored))" else " (skipped: \($floored))" end) else "" end)),
     fallback: $tc.fallback,
     bucket: (if $tc.pick.bucket == null then null
              else {provider: $tc.pick.i.id, id: $tc.pick.bucket.id, remaining: $tc.pick.bucket.remaining, resets_at: ($tc.pick.bucket.resets_at // null)} end),
     pace: ($tc.pick.pace // null), instance_id: ($tc.pick.i.id // null), driver: ($tc.pick.i.driver // null),
     model: model($tc), options: options($tc), wanted_model: model($wc), wanted_options: options($wc),
     wanted_instance_id: ($wc.pick.i.id // null), wanted_fallback: $wc.fallback,
     owner_go: ($tc.pick.went == true)}' "$quota" || sa_tooling "$quota: cannot be read"
