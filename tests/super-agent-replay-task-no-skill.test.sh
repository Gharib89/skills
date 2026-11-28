#!/usr/bin/env bash
# Replay: at the 19 Nov skills refresh the super agent launched a thread with a
# hand-written prompt where an owner skill covered the work (the audit of 18 Nov
# records the same shape; issue #1389, decision #1354). Nothing made a task launch say
# whether a skill runs it. The incident version is the scripts at d8515435 (19 Nov),
# which have no `launch task` form at all; the version before this fix, c163d6e7, has
# the form and launches a task that names neither. Fixed: a task launch with neither
# `--skill <name>` nor `--no-skill` is refused (`no_skill_choice`) before anything is
# routed, placed or recorded, and either flag launches it.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-launch-lib.sh
T() { # <slug> [<flags>...]: the task launch on this machine
  local slug=$1; shift
  bash "$s/launch.sh" task "$slug" --job code --fleet "$fleet" --ledger "$led" --quota "$quota" --machine home "$@"
}

reset
out=$(T tidy-docs --ask "Tidy the docs" --repo $repo); rc=$?
check_rc "a task launch naming no skill and no --no-skill is refused, exit 1" 1 "$rc"
check "its reason is no_skill_choice" "false no_skill_choice" "$(jq -r '"\(.launch) \(.reason)"' <<<"$out" 2>/dev/null)"
check "nothing is recorded" none "$([ -f "$led" ] && jq -r '.entries | keys | join(",") | if . == "" then "none" else . end' "$led" || echo none)"

reset
out=$(T tidy-docs --ask "Tidy the docs" --repo $repo --no-skill); rc=$?
check_rc "--no-skill launches it" 0 "$rc"
check "its message is the bare ask, then the contract line" "Tidy the docs" "$(jq -r '.args.message | split("\n")[0]' <<<"$out")"

reset
out=$(T grill-x --ask "the plan" --skill grilling); rc=$?
check_rc "--skill launches it" 0 "$rc"
check "its message invokes the skill" "/grilling the plan" "$(jq -r '.args.message | split("\n")[0]' <<<"$out")"

reset
out=$(T both --ask "x" --skill grilling --no-skill 2>&1); rc=$?
check_rc "--skill and --no-skill together are a usage error" 2 "$rc"

finish
