#!/usr/bin/env bash
# Probe this machine, the linked T3 environments, GitHub and each provider's
# quota command, and propose the fleet file: the owner's machines, providers,
# accounts, active repos and standing waivers, which the super agent reads instead
# of the skill text. --propose prints the proposal and writes nothing, so the owner
# reads it and confirms first; --write then writes it.
#
#   setup (--propose | --write) [--fleet <file>] [--name <machine>]
#         [--instances <file>] [--settings <file>]
#         [--ssh <machine>=<ssh string>]... [--check-only <machine>=<ssh string>]...
#
# --fleet defaults to `super-agent/fleet.json` under $XDG_CONFIG_HOME
# (`~/.config` when unset), the user-scope path the owner keeps in their
# dotfiles. --name is this machine's key, `hostname` by default; its entry records
# `hostname`, which `launch` holds its --machine to. A re-run
# merges: what a probe measured (cores, RAM, GPU, reachability, each provider's
# status, the GitHub accounts) is refreshed, and everything else (slots,
# thresholds, quota commands, active repos, waivers, any key the owner added)
# keeps the file's value, so an owner's edit survives (a quota command a
# previous setup recorded is kept too: fix one by hand in the file, or delete it
# there and re-run), except a `last-fix-after-cap` waiver still holding the old
# default condition, which is rewritten to the current one (any other text is
# kept and named in a warning). A machine the file holds
# and T3 no longer lists is kept. A machine's slots are the lesser of half
# its cores and its RAM over the per-thread floor, at least 1, and this
# machine keeps 1 slot (`reserve`) for the owner's messages. This machine is
# measured by `probe.sh`. A reachable linked machine whose ssh test passed is
# measured by the same probe run over that ssh (its text on stdin, since the
# machine has no checkout). The probe's one JSON line is merged under that
# machine (cores, RAM, GPU, `clis`, `gh_logins`), and its slots, load
# threshold and `proposed_slots` are computed from it. A machine probed before
# keeps the file's slots and load threshold (the owner's edits) and only
# `proposed_slots` moves; one never probed takes the computed ones, since
# nobody could have chosen them. A machine that is unreachable, or whose probe
# fails, keeps its previous facts and is probed on the next run that finds it
# reachable.
#
# Every linked machine also carries a tested `ssh` string, and --check-only adds a
# check-only machine: setup.d/machines.sh says how.
#
# --settings names T3's own settings file: a row has no `homePath` (measured), but
# `providerInstances.<id>.config.homePath` there is the Claude instance's account
# directory, used for a row that carries none.
#
# --instances names the saved answer of the `orchestrator_capabilities` tool (the
# whole answer, or its `providers` array): one row per T3 provider instance, each
# with `providerInstanceId`, `driverKind` and `constraints`, and optionally a
# `homePath`. Measured 2026-11-08: a row has no `enabled` flag (a disabled one
# says "Provider instance is disabled." in `constraints`), and an instance whose
# login is gone says "Provider is not authenticated." there. Each enabled row
# becomes a provider keyed by its instance id: `driver` (`claudeAgent` is
# `claude`; other kinds keep their name), `quota_command`, `env` (a Claude
# instance's `CLAUDE_CONFIG_DIR` from its `homePath`, else the owner's to set),
# `auth_command` (`claude auth status` for Claude), `status` and `reason` from
# running the quota command under that `env`, and `auth` (`ok`, `failed`,
# `unknown`) with `auth_reason`: T3's own verdict where its constraints give one,
# else the auth command's exit, recorded with `auth_source` (`t3` or `command`) and
# `auth_checked` (UTC time), which `quota.sh` reads. A `cursor` instance has no
# auth command (`agent` can be the Grok binary), so empty constraints read `ok`.
# Every provider also gets `weekly_weight` 1 (how many times larger its weekly
# quota counts when `route` ranks instances: the owner sets a number) and the file
# `five_hour_floor` 0.1 and `weekly_reserve` 0.05 (fractions under which `route`
# skips an instance); a codex instance also its own `five_hour_floor` 0.3 and
# `weekly_reserve` 0.1, which beat the file's for it (a Codex review request is
# declined under them, `review-check`). A re-run keeps the owner's values; a
# provider floor outside 0 to 1 is refused by name. The instances answer
# carries each `weekly_weight`.
# A `pi` instance's quota is agy's. The legacy CLI-named `claude` and `codex`
# keys give way to T3 rows of their drivers, enabled or disabled, so a driver T3 lists
# only disabled keeps no CLI-named entry. A provider entry keyed by an instance T3 reports disabled is removed; one
# T3 no longer lists is too, unless it is CLI-named or no T3 row shares its driver;
# `removed` names every key dropped, legacy CLI keys included. The `agy` provider is still
# probed by its CLI. Without --instances the providers are the three CLIs, as
# before.
# The fleet file's `routes` table: setup.d/routes.sh.
#
# stdout: {fleet_file, written, fleet, warnings, ssh_refused, removed, instances, home}: `fleet` the merged
#         file as it is or would be written, `removed` the provider keys dropped from the
#         file's own (`[]` for none), `warnings` one string per probe
#         that failed (T3 environments, GitHub accounts, a linked machine's probe
#         over ssh); `ssh_refused` one {machine, ssh, reason}
#         per machine whose ssh test failed; a provider whose quota command
#         fails is `unavailable` with a `reason` in `fleet.providers` (a `cursor` or `grok` one is `unknown`: no usage read exists), not a
#         warning; `instances` one {instance_id, driver, quota_source, auth,
#         auth_reason, status} per enabled instance; `home` the super agent folder,
#         {folder, settings, written, guard, call_guard, watch_guard, question_flag, observe,
#         stale, project_id, needs}: --write rewrites the folder's generated
#         `.claude/settings.local.json` (the hooks) and `.claude/settings.json`
#         (the context floor cut, reference/setup.md), `stale` is
#         {settings, entries, unreadable} or null, and
#         `written` is true only when both were written, and
#         `needs` holds one Needs you line per missing hook entry, stale
#         user-settings entry, unreadable user settings, cut not written (the
#         line names why) or cut switching no skill off (project_id is null:
#         setup reads no projects, the handover does)
# exit: 0 a proposal or a write, failed probes included · 2 usage, a fleet file
#       that is not JSON, has a field of the wrong shape or a retired `brief`
#       line under a repo or machine, a machine probe
#       (hostname, nproc, free, uptime) that failed, or a write that failed
#
# Linux only: see the operating system line in SKILL.md.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
source "$(dirname "${BASH_SOURCE[0]}")/lib/ssh.sh" || { printf '{"error":"cannot source lib/ssh.sh"}\n'; exit 2; }

usage='usage: setup (--propose | --write) [--fleet <file>] [--name <machine>] [--instances <file>] [--settings <file>] [--ssh <machine>=<ssh string>]... [--check-only <machine>=<ssh string>]...'
sa_help "$usage" "$@"
fleet_file=$sa_default_fleet
name='' write=false mode='' instances_file='' settings_file='' ssh_given='{}' check_only='{}'
while [ $# -gt 0 ]; do
  case $1 in
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet_file=$2; shift 2 ;;
    --name) sa_flag_value "$usage" "${2:-}"; name=$2; shift 2 ;;
    --ssh|--check-only) sa_flag_value "$usage" "${2:-}"; case $2 in ?*=?*) ;; *) sa_tooling "$usage" ;; esac
      if [ "$1" = --ssh ]; then ssh_given=$(jq -c --arg k "${2%%=*}" --arg v "${2#*=}" '.[$k] = $v' <<<"$ssh_given")
      else check_only=$(jq -c --arg k "${2%%=*}" --arg v "${2#*=}" '.[$k] = $v' <<<"$check_only"); fi
      shift 2 ;;
    --instances) sa_flag_value "$usage" "${2:-}"; instances_file=$2; shift 2 ;;
    --settings) sa_flag_value "$usage" "${2:-}"; settings_file=$2; shift 2 ;;
    --propose) mode=propose; shift ;;
    --write) mode=write write=true; shift ;;
    *) sa_tooling "$usage" ;;
  esac
done
[ -n "$mode" ] || sa_tooling "$usage"
rows='[]' all_rows='[]'
if [ -n "$instances_file" ]; then
  [ -f "$instances_file" ] || sa_tooling "$instances_file: no such file"
  jq -e . "$instances_file" >/dev/null 2>&1 || sa_tooling "$instances_file: not JSON"
  rows=$(jq -c 'if type == "array" then . else .providers end | if type == "array" then . else null end' "$instances_file")
  jq -e 'type == "array" and all(.[]; type == "object" and (.providerInstanceId | type) == "string" and (.driverKind | type) == "string")' <<<"$rows" >/dev/null 2>&1 \
    || sa_tooling "$instances_file: every row needs a providerInstanceId and a driverKind"
  # a row carries no home path: T3's settings file holds it, at providerInstances.<id>.config.homePath
  if [ -n "$settings_file" ]; then
    [ -f "$settings_file" ] || sa_tooling "$settings_file: no such file"
    jq -e '.providerInstances | type == "object"' "$settings_file" >/dev/null 2>&1 || sa_tooling "$settings_file: no providerInstances object"
    rows=$(jq -c --slurpfile t "$settings_file" '[.[] | . as $r | ($t[0].providerInstances[$r.providerInstanceId].config.homePath // null) as $h
      | if $r.homePath == null and ($h | type) == "string" then . + {homePath: $h} else . end]' <<<"$rows")
  fi
  # enabled: T3 reports a disabled instance in `constraints`, there is no flag
  all_rows=$rows
  rows=$(jq -c '[.[] | select([.constraints[]? | strings | test("disabled"; "i")] | any | not)]' <<<"$rows")
fi
host=$(hostname 2>/dev/null) || sa_tooling "cannot read this machine's name"
[ -n "$name" ] || name=$host
existing='{}'
if [ -f "$fleet_file" ]; then
  jq -e . "$fleet_file" >/dev/null 2>&1 || sa_tooling "$fleet_file: not JSON"
  # A wrong shape would be dropped silently by the merge below, so it is refused by name.
  bad=$(jq -r "$sa_quota_jq"'if type != "object" then "the file must be an object"
    elif ((.machines // {}) | type) != "object" then "machines must be an object"
    elif ((.providers // {}) | type) != "object" then "providers must be an object"
    elif ([(.machines // {})[] | objects | .ssh | select(. != null and type != "string")] | length) > 0 then "every machine ssh must be a string"
    elif ([(.machines // {})[] | objects | .logs | select(. != null and (type != "array" or any(.[]; type != "string")))] | length) > 0 then "every machine logs must be an array of strings"
    elif ([(.providers // {})[] | objects | .quota_command | select(. != null and type != "string")] | length) > 0 then "quota_command must be a string"
    elif ([(.providers // {})[] | objects | .weekly_weight // 1 | select(type != "number" or . <= 0)] | length) > 0 then "weekly_weight must be a number above 0"
    elif fleet_floor_error != null then fleet_floor_error
    elif ((.waivers // []) | type) != "array" then "waivers must be an array"
    elif ((.active_repos // []) | type) != "array" then "active_repos must be an array"
    elif ((if .work_week == null then [1] else .work_week end) | type == "array" and length > 0 and length == (unique | length) and all(type == "number" and . >= 0 and . <= 6 and . == floor)) | not then "work_week must be a non-empty list of distinct weekday numbers 0 to 6"
    else empty end' "$fleet_file")
  [ -z "$bad" ] || sa_tooling "$fleet_file: $bad"
  sa_fleet_no_brief "$fleet_file"
  existing=$(cat "$fleet_file")
fi

floor_gb=4
warnings='[]'
warn() { warnings=$(jq -c --arg w "$1" '. + [$w]' <<<"$warnings"); }

# The last-fix waiver never covered ship's local review (#1248). The merge keeps
# the file's value over the proposal, so a file holding the old default text is
# rewritten to the new one here; an owner's own text is kept and named.
last_fix_old='The last fix after the review cap is reached may merge without another review round: record it in the PR body.'
last_fix_new='The last fix after the review cap is reached may merge without another host review round; this does not skip ship'"'"'s local review of that fix, which still runs: record both in the PR body.'
existing=$(jq -c --arg o "$last_fix_old" --arg n "$last_fix_new" \
  'if (.waivers | type) == "array" then .waivers |= map(if .id == "last-fix-after-cap" and .condition == $o then .condition = $n else . end) else . end' <<<"$existing")
own=$(jq -r --arg n "$last_fix_new" 'first(.waivers[]? | select(.id == "last-fix-after-cap" and .condition != $n)) | .condition // empty' <<<"$existing")
[ -z "$own" ] || warn "last-fix-after-cap: the file's condition is not the default, so it was kept; check it does not skip ship's local review: $own"

# a T3 row's driver as the fleet file names it: T3's claudeAgent is the fleet's claude
driver_jq='def driver: if .driverKind == "claudeAgent" then "claude" else .driverKind end;'
# One machine's facts and proposal from a probe line: slots the lesser of half
# its cores and its RAM over the floor, at least 1. A GPU read that failed is
# left out of the facts, so the file keeps what it holds.
machine_jq='def machine($p; $gb; $extra):
  ([([($p.cores / 2 | floor), ($p.ram_gb / $gb | floor)] | min), 1] | max) as $slots
  | {facts: ({probed: true, cores: $p.cores, ram_gb: $p.ram_gb, clis: $p.clis, gh_logins: $p.gh_logins, proposed_slots: $slots}
             + (if $p.gpu_failed then {} else {gpu: $p.gpu} end)),
     proposal: ({slots: $slots, max_load: $p.cores, gpu: null} + $extra)};'

# This machine, measured by the same probe a linked machine runs.
probe_out=$(bash "$(dirname "${BASH_SOURCE[0]}")/probe.sh" --json 2>/dev/null </dev/null) \
  || sa_tooling "$(jq -r '.error // "probe.sh failed"' <<<"$probe_out" 2>/dev/null || echo "probe.sh failed")"
local_m=$(jq -c "$machine_jq"' machine(.; $f; {reserve: 1})' --argjson f "$floor_gb" <<<"$probe_out")
! jq -e .gpu_failed >/dev/null <<<"$probe_out" || warn "nvidia-smi failed: gpu left as the file has it"
facts=$(jq -cn --arg n "$name" --arg h "$host" --argjson m "$local_m" '{machines: {($n): ($m.facts + {hostname: $h})}}')
proposed=$(jq -cn --arg n "$name" --argjson m "$local_m" --argjson f "$floor_gb" --arg last_fix "$last_fix_new" \
  '{machines: {($n): $m.proposal}, thread_ram_floor_gb: $f, active_repos: [], work_week: [1,2,3,4,5], five_hour_floor: 0.1, weekly_reserve: 0.05,
    waivers: [
      {id: "codex-usage-limit", condition: "Codex answers a review request with a usage-limit notice: drive the fallback reviewer and record Codex as not landed; do not hold the merge gate for it."},
      {id: "offline-live-e2e", condition: "A live end-to-end proof needs a real T3 server or other machines: prove it through the scripts over fake CLIs and say so in the PR body."},
      {id: "last-fix-after-cap", condition: $last_fix}]}')

source "$(dirname "${BASH_SOURCE[0]}")/setup.d/machines.sh" || { printf '{"error":"cannot source setup.d/machines.sh"}\n'; exit 2; }
linked_machines

# GitHub accounts, the active one marked.
if acct=$(gh auth status --json hosts 2>/dev/null </dev/null) \
    && jq -e '.hosts["github.com"] | type == "array"' <<<"$acct" >/dev/null 2>&1; then
  facts=$(jq -c --argjson a "$acct" '.github_accounts = [$a.hosts["github.com"][] | {login, active}]' <<<"$facts")
else
  warn "gh auth status failed: no GitHub accounts recorded"
fi

# Each provider's quota command, run once. It is recorded as the owner reads it
# back, and the provider is `unavailable` with the reason when it does not print
# a quota: the router skips it, and the owner can fix the command in the file
# and re-run, which probes the command the file holds.
# The server exits on end of input before it answers request 2 (measured, codex
# 0.166.0), so the requests are followed by a `sleep` that holds stdin open.
codex_cmd="{ printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"super-agent\",\"version\":\"0\"}}}' '{\"jsonrpc\":\"2.0\",\"method\":\"initialized\"}' '{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"account/rateLimits/read\"}' ; sleep 4; } | timeout 15 codex app-server"
# run_quota and probe_instance (a T3 instance as a provider) live apart: the
# functions read this script's variables and write $facts, $proposed and $warnings.
source "$(dirname "${BASH_SOURCE[0]}")/setup.d/instances.sh" || { printf '{"error":"cannot source setup.d/instances.sh"}\n'; exit 2; }
# provider: <name> <quota command> <jq test that the output holds a quota>
probe_provider() {
  local p=$1 cmd test=$3
  cmd=$(jq -r --arg p "$p" --arg d "$2" '.providers[$p].quota_command // $d' <<<"$existing")
  run_quota "$cmd" "$test" "$p" '{}'
  facts=$(jq -c --arg p "$p" --arg s "$q_status" --argjson r "$q_reason" \
    '.providers[$p] = {status: $s, reason: $r}' <<<"$facts")
  proposed=$(jq -c --arg p "$p" --arg c "$cmd" '.providers[$p] = {driver: $p, quota_command: $c}' <<<"$proposed")
}
claude_cmd='claude -p "/usage" --output-format json' claude_test='(.result | type) == "string"'
codex_test='.id == 2 and (.result.rateLimits | type) == "object"' agy_cmd='agy -p /usage --output-format json' agy_test='.status == "SUCCESS"'

while IFS= read -r row; do [ -z "$row" ] || probe_instance "$row"; done < <(jq -c '.[]' <<<"$rows")
# the CLI-named providers, for each driver no T3 row lists, enabled or not: one T3
# lists only disabled is the owner's off switch, so its CLI key is not proposed either
covered() { jq -e --arg d "$1" "$driver_jq"' any(.[]; driver == $d)' <<<"${2:-$rows}" >/dev/null; } # <driver> [<rows>]
covered claude "$all_rows" || probe_provider claude "$claude_cmd" "$claude_test"
covered codex "$all_rows" || probe_provider codex "$codex_cmd" "$codex_test"
probe_provider agy "$agy_cmd" "$agy_test"

# A legacy CLI-named claude or codex key gives way to the T3 rows of its driver, enabled
# or disabled: route would otherwise launch on an instance T3 lacks or switched off.
keys_before=$(jq -c '(.providers // {}) | keys' <<<"$existing")
for d in claude codex; do
  covered "$d" "$all_rows" && ! jq -e --arg d "$d" 'any(.[]; .providerInstanceId == $d)' <<<"$rows" >/dev/null \
    && existing=$(jq -c --arg d "$d" 'del(.providers[$d])' <<<"$existing")
done
[ -z "$instances_file" ] || drop_stale_instances
removed=$(jq -cn --argjson b "$keys_before" --argjson e "$existing" '$b - ($e.providers // {} | keys)')

# proposal < the file's own values < the probed facts
merged=$(jq -cn --argjson p "$proposed" --argjson e "$existing" --argjson f "$facts" '$p * $e * $f')

source "$(dirname "${BASH_SOURCE[0]}")/setup.d/routes.sh" || { printf '{"error":"cannot source setup.d/routes.sh"}\n'; exit 2; }
merge_routes

if $write; then sa_write "$fleet_file" "$merged"; fi
sa_home "$write"
jq -cn --arg f "$fleet_file" --argjson w "$write" --argjson m "$merged" --argjson warn "$warnings" --argjson sr "$ssh_refused" --argjson rows "$rows" --argjson home "$home" --argjson rm "$removed" \
  '{fleet_file: $f, written: $w, fleet: $m, warnings: $warn, ssh_refused: $sr, removed: $rm, home: $home,
    instances: [$rows[] | .providerInstanceId as $k | $m.providers[$k] as $v
      | {instance_id: $k, driver: $v.driver,
         weekly_weight: ($v.weekly_weight // 1),
         quota_source: (if ($v.env // {}) == {} then (if $v.driver == "claude" then "the default account" else "the caller\u0027s own account" end) else ($v.env | to_entries | map("\(.key)=\(.value)") | join(" ")) end),
         auth: $v.auth, auth_reason: $v.auth_reason, status: $v.status}]}'
