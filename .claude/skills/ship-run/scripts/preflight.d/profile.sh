#!/usr/bin/env bash
# preflight: the profile read, its headings, Schema, Host, reviewer and ruleset checks. Sourced by ../preflight.sh, never run.
# shellcheck disable=SC2034,SC2154 # variables the sourcing script sets and reads

# Profile: presence, the fourteen headings in order, the Schema line, and the
# Host cross-check. `ship_profile_path` carries which checkout it is read from,
# and why.
here=$(git rev-parse --show-toplevel)
profile=$(ship_profile_path)
ship_skill="$SHIP_SCRIPTS/../SKILL.md"
if [ ! -f "$profile" ]; then
  reasons+=("profile missing: $profile; run /setup-skills")
else
  expected=$'Host\nWorktree\nLocal gate\nCI\nReviewers\nCoding standards\nVerification\nVersioning and changelog\nPR\nPublic surface\nTriage\nDocs sync\nCurrent docs\nCloud lane'
  actual=$(grep -E '^## ' "$profile" | sed 's/^## //; s/ *$//')
  if [ "$actual" != "$expected" ]; then
    detail=$(diff <(printf '%s\n' "$expected") <(printf '%s\n' "$actual") | grep -E '^[<>]' | sed 's/^< /missing or misplaced: /; s/^> /unexpected: /' | paste -sd';')
    reasons+=("profile invalid: headings; $detail")
  fi
  reads=$(ship_frontmatter "$ship_skill" profile-schema)
  shipv=$(ship_frontmatter "$ship_skill" version)
  schema=$(awk '/^## /{exit} /^Schema: /{print $2; exit}' "$profile")
  case $schema in
    '') reasons+=("profile invalid: no Schema line; run /setup-skills") ;;
    "$reads") ;;
    *) if [ "$schema" -lt "$reads" ] 2>/dev/null; then
         reasons+=("profile invalid: schema $schema, ship expects $reads; run /setup-skills")
       else
         reasons+=("profile invalid: schema $schema, ship $shipv reads $reads; refresh ship")
       fi ;;
  esac
  declared=$(ship_profile_line Host Host "$profile" | tr -d ' `')
  [ "$declared" = "$SHIP_HOST" ] || reasons+=("profile invalid: Host mismatch (profile says '${declared:-nothing}', remote is $SHIP_HOST)")

  # The phase-4 loop's bound, optional so a profile without the line keeps
  # running. A value that is not a count is refused rather than read as the
  # default: a typo there would silently change how many rounds a run spends.
  line=$(ship_section Reviewers "$profile" | awk '/^### / { done = 1 }
    !done && /^Self-review cap:/ { v = $0; sub(/^Self-review cap:[ \t]*/, "", v); sub(/[ \t\r]+$/, "", v); print "=" v; done = 1 }')
  if [ -z "$line" ]; then
    self_review_cap=3
  elif [[ ${line#=} =~ ^[1-9][0-9]*$ ]]; then
    self_review_cap=${line#=}
  else
    reasons+=("profile invalid: Self-review cap: ${line#=} is not a whole number of rounds, 1 or more")
  fi

  # The optional cloud-lane merge line, which `merge` reads as yes or no. Any
  # other word is refused rather than read as the default no: a typo there would
  # silently keep a sandbox from merging.
  line=$(ship_sandbox_merge "$(cat "$profile")")
  case $line in
    '' | yes | no) ;;
    *) reasons+=("profile invalid: Sandbox merge: $line is not yes or no") ;;
  esac

  # The reviewer blocks, through the one parser. Refused here rather than at
  # phase 7 because a run that reaches phase 7 has already spent itself, and
  # because a fallback naming nobody would sit there unfired: the loop would
  # read as healthy while no second reviewer ever ran. A read loop, not
  # mapfile, for the Bash 3.2 reason the composed-skills loop in ../preflight.sh
  # gives.
  rows=$(ship_reviewers "$(cat "$profile")")
  while IFS= read -r reason; do
    [ -z "$reason" ] || reasons+=("$reason")
  done < <(ship_reviewer_reasons "$rows" "$here")

  # The one reviewer fact the host can settle. Every other check above reads the
  # block against itself; this one reads it against the setting that actually
  # drives the loop, because a `Trigger:` the ruleset disagrees with is what let
  # #182 spend nine rounds against `Cap: 3`.
  #
  # Scoped to the Copilot login, because `copilot_code_review` governs that
  # reviewer alone. An unreadable answer warns and continues: preflight refuses a
  # profile that is wrong, and admits one it could not check.
  copilot_row=$(ship_copilot_row "$(host_copilot_login)" "$rows")
  copilot_name=${copilot_row%%	*}
  copilot_trigger=${copilot_row#*	}
  review_on_push=""
  if [ -n "$copilot_trigger" ]; then
    if review_on_push=$(host_copilot_review_on_push); then
      reason=$(ship_copilot_trigger_reason "$copilot_name" "$copilot_trigger" "$review_on_push")
      [ -z "$reason" ] || reasons+=("$reason")
    else
      echo "warning: could not read the copilot_code_review ruleset; $copilot_name Trigger: $copilot_trigger is unchecked" >&2
    fi
  fi
  reviewers=$(jq -c --arg n "$copilot_name" --arg r "$review_on_push" \
    'map({name, review_on_push: (if .name == $n and ($r == "true" or $r == "false") then ($r == "true") else null end)})' <<<"$rows")
fi
