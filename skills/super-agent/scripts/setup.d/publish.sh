# Sourced by setup.sh, which owns `warn`: T3 Connect only reaches the owner's phone
# while it publishes agent activity, which the posture switch (posture.sh) turns
# on and off. A status that says otherwise, or fails, is a warning, never a stop.

# publish_check: warn when `t3 connect status` does not report publishing enabled,
# unless the posture (beside the default ledger, judged by setup's fleet file) wants
# it off, as in off hours. A posture that cannot be read leaves the warning on.
publish_check() {
  local out line want
  if ! out=$(t3 connect status 2>/dev/null </dev/null); then
    warn "t3 connect status failed: could not tell whether T3 Connect publishes agent activity to the phone"
    return 0
  fi
  line=$(sa_publish_line "$out")
  [ "${line##*: }" != enabled ] || return 0
  # shellcheck disable=SC2154  # fleet_file comes from setup.sh, sa_default_ledger from lib/posture.sh
  want=$(sa_posture "$sa_default_ledger" "$fleet_file" 2>/dev/null | jq -r '.publish // empty' 2>/dev/null)
  [ "$want" = off ] || warn "T3 Connect publishing is off (${line:-no Publish agent activity line in t3 connect status}), so the phone gets nothing; \`t3 connect publish\` turns it on"
}
