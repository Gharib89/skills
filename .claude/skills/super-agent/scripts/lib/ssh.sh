# Key-only SSH to a fleet machine's `ssh` string, shared by setup's test and
# probe, placement's load reading and the machine check: batch mode, so no
# password or passphrase prompt; strict host keys, so a host key ssh does not
# already know is never accepted; one attempt with a 6 second connect timeout.
# shellcheck disable=SC2034  # read by the scripts that source this
sa_ssh_opts=(-o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=6)

# sa_ssh_reason <ssh's stderr>: why a call failed, `unknown-host-key` when the host
# key is not known (the owner connects once by hand), else the last error line (ssh's,
# or the remote command's own, such as a missing `t3`).
sa_ssh_reason() {
  if grep -q 'Host key verification failed' <<<"$1"; then echo unknown-host-key
  else sa_last_line "$1"; fi
}

# sa_last_line <text>: its last non-blank line.
sa_last_line() { grep -v '^[[:space:]]*$' <<<"$1" | tail -n1; }

# sa_ssh_target_ok <ssh string>: false for one starting with -, which ssh would
# read as an option, never a destination.
sa_ssh_target_ok() { [[ $1 != -* ]]; }

# sa_ssh_probe <ssh string>: run probe.sh on that machine, its text on stdin
# through `bash -s` since the machine has no checkout. Prints probe.sh's stdout
# and returns ssh's exit status (1 for a string sa_ssh_target_ok refuses); ssh's
# own stderr is the caller's to keep or drop.
sa_ssh_probe() {
  sa_ssh_target_ok "$1" || return 1
  ssh "${sa_ssh_opts[@]}" "$1" bash -s -- --json < "$(dirname "${BASH_SOURCE[0]}")/../probe.sh"
}

# sa_linked_machines <fleet file>: "<machine>\t<ssh string>" per linked machine, one per line: a
# fleet machine with an environment id and an `ssh` string. A check-only machine is never one.
# Read by posture.sh (the publishing switch) and the scorecard (the machine's service log).
sa_linked_machines() {
  jq -r '(.machines // {}) | to_entries[] | select((.value | type) == "object" and (.value.environment_id // "") != "" and (.value.ssh | type) == "string" and .value.ssh != "" and .value.check_only != true) | [.key, .value.ssh] | @tsv' "$1" 2>/dev/null
}
