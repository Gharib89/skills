# Sourced by setup.sh, which owns `warn`: T3 Connect only reaches the owner's phone
# while it publishes agent activity, which the posture switch (posture.sh) turns
# on and off. A status that says otherwise, or fails, is a warning, never a stop.

# publish_check: warn when `t3 connect status` does not report publishing enabled.
publish_check() {
  local out line
  if ! out=$(t3 connect status 2>/dev/null </dev/null); then
    warn "t3 connect status failed: could not tell whether T3 Connect publishes agent activity to the phone"
    return 0
  fi
  line=$(sed -n '/^[[:space:]]*Publish agent activity:/{s/^[[:space:]]*//;p;q;}' <<<"$out")
  [ "${line##*: }" = enabled ] || warn "T3 Connect publishing is off (${line:-no Publish agent activity line in t3 connect status}), so the phone gets nothing; \`t3 connect publish\` turns it on"
}
