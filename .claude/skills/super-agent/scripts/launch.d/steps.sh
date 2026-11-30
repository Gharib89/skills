# The steps `launch.sh` shares between its forms, sourced by it before its `record` and
# `task` words: a script's answer (`sub`), the ledger write of a launch answer's
# `record`, the fleet and machine checks, the no-launch answer and the route. They read
# the caller's $here, $usage and flag variables.

# shellcheck disable=SC2154,SC2034  # here, usage and the flag variables come from launch.sh; route, use, selection, routed, why, host, fields and base are read there
source "$here/lib/blockers.sh" || sa_tooling "cannot source lib/blockers.sh"

# sub <script> <args>...: one script's answer in $out and its exit in $rc. Its exit 2
# is this script's own, carrying its message.
sub() {
  local s=$1; shift
  out=$(bash "$here/$s.sh" "$@" 2>/dev/null </dev/null); rc=$?
  [ "$rc" != 2 ] || sa_tooling "$s: $(jq -r '.error // "failed"' <<<"$out" 2>/dev/null)"
}
# rec_fields <record>: a launch answer's `record` as the ledger flags in $fields.
rec_fields() {
  local a env br why; env=$(jq -r '.environment_id // empty' <<<"$1") br=$(jq -r '.branch // empty' <<<"$1")
  why=$(jq -r '.route_reason // empty' <<<"$1")
  fields=(${br:+--branch "$br"} --instance "$(jq -r .instance_id <<<"$1")"
    --model "$(jq -r .model <<<"$1")" --effort "$(jq -r .effort <<<"$1")" ${env:+--environment "$env"}
    --job "$(jq -r .job <<<"$1")" --routed "$(jq -r .routed <<<"$1")" ${why:+--route-reason "$why"})
  while IFS= read -r a; do fields+=(--area "$a"); done < <(jq -r '.areas[]' <<<"$1")
}
# rec_add <record> <flag>...: `ledger add` its entry to $ledger, a task keyed by its
# slug (its repo kept, when it has one) or the ticket, with the flags given.
rec_add() {
  local r=$1 k tr; k=$(jq -r .key <<<"$r"); shift; rec_fields "$r"
  fields+=(--machine "$(jq -r .machine <<<"$r")" "$@")
  if [ "$(jq -r .kind <<<"$r")" = task ]; then
    [ "$(jq -r .interactive <<<"$r")" != true ] || fields+=(--interactive)
    tr=$(jq -r '.repo // empty' <<<"$r")
    sub ledger --ledger "$ledger" add --task "${k#task:}" ${tr:+--repo "$tr"} "${fields[@]}"
  else
    sub ledger --ledger "$ledger" add --repo "${k%#*}" --number "${k##*#}" --kind "$(jq -r .kind <<<"$r")" "${fields[@]}"
  fi
}

# rec_open: true when the last `rec_add` was refused only because the entry is open
# already (a rethread's launch, whose open entry records it).
rec_open() { [ "$rc" != 0 ] && jq -e '.error | endswith("is already in the ledger")' <<<"$out" >/dev/null 2>&1; }

# fleet_ok: the fleet file and --machine checks every launch makes before anything else.
fleet_ok() {
  [ -f "$fleet" ] || sa_tooling "$fleet: no such file, run setup"
  jq -e '(.merge_gate_ruler // "owner") | IN("owner", "super-agent")' "$fleet" >/dev/null 2>&1 \
    || sa_tooling "$fleet: merge_gate_ruler must be \"owner\" or \"super-agent\""
  # --machine must be this machine: a key carried in the agent's notes would otherwise
  # pick where the thread runs and what the claim and the ledger say (#1332).
  host=$(hostname 2>/dev/null) || sa_tooling "cannot read this machine's name"
  jq -e --arg m "$machine" --arg h "$host" '.machines[$m] | type == "object" and (.hostname // $m) == $h' "$fleet" >/dev/null 2>&1 \
    || sa_tooling "--machine $machine is not this machine ($host) in $fleet: pass this machine's own fleet key, or run setup here"
  # An answer that does not launch leaves no file, so a stale one is never recorded.
  [ -z "$outf" ] || rm -f "$outf"
}
# answer <reason> <detail json>: no launch, exit 1
answer() { jq -cn --arg k "$key" --arg r "$1" --argjson d "$2" '{key: $k, launch: false, reason: $r, detail: $d}'; exit 1; }
# route_pick: route $job (and $size for code) into $route, $use, $selection, $routed
# and $why (the launched rung's fallback reason, empty for none),
# or answer `no_instance` or `ask`. A raise climbs only code's rungs: any other job
# relaunches on its own route.
route_pick() {
  local sz=()
  [ "$job" != code ] || sz=(--size "$size" ${raise:+--raise "$raise"})
  sub route --job "$job" ${sz[@]+"${sz[@]}"} --fleet "$fleet" --quota "$quota" ${named:+--instance "$named"} ${model:+--model "$model"} ${go:+"$go"}
  [ "$rc" = 0 ] && jq -e 'type == "object"' <<<"$out" >/dev/null 2>&1 || sa_tooling "route gave no answer"
  route=$out
  jq -e '.instance_id != null' <<<"$route" >/dev/null || answer no_instance "$(jq -c '{reason}' <<<"$route")"
  ask=$(jq -r .ask <<<"$route")
  if [ "$ask" = true ] && [ -z "$wanted" ]; then answer ask "$(jq -c '{wanted, wanted_instance_id, tier, bucket, reason}' <<<"$route")"; fi
  use=tier; if [ "$ask" = true ] && [ "$wanted" = yes ]; then use=wanted; fi
  routed=route; [ -z "$named$model" ] || routed=owner
  why=$(jq -r --arg u "$use" 'if $u == "wanted" then .wanted_fallback else .fallback end // empty' <<<"$route")
  selection=$(jq -c --arg u "$use" '(if $u == "wanted" then {instanceId: .wanted_instance_id, model: .wanted_model, options: .wanted_options}
    else {instanceId: .instance_id, model, options} end
       | with_entries(select(.value != null)))' <<<"$route")
}
# blocked_hold: answer `waiting` when GitHub lists an open `blocked_by` edge on the ticket,
# whatever --blocked-by said, after recording its waiting row; the claim is not yet taken, so
# none is posted. Only a ship launch calls it: a triage launch is not held, since triage is
# often what sets the edges.
blocked_hold() {
  local blockers reason
  blockers=$(sa_open_blockers "$repo" "$number") || sa_tooling "cannot read $repo#$number's blockers on GitHub"
  [ "$blockers" != '[]' ] || return 0
  reason="blocked on GitHub by $(jq -r 'join(", ")' <<<"$blockers")"
  bash "$here/ledger.sh" --ledger "$ledger" wait "$key" --reason "$reason" >/dev/null 2>&1 \
    || sa_tooling "cannot record $key as waiting"
  answer waiting "$(jq -cn --arg r "$reason" --argjson b "$blockers" '{reason: $r, blockers: $b, considered: []}')"
}
# base_of <owner/name>: the repo's default branch into $base, the base a worktree starts from.
base_of() {
  local raw
  raw=$(gh api "repos/$1" 2>/dev/null </dev/null) && base=$(jq -r '.default_branch // empty' <<<"$raw") && [ -n "$base" ] \
    || sa_tooling "cannot read the default branch of $1"
}
