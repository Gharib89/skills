# A linked machine's threads, read with the T3 CLI on that machine over SSH (ADR
# 0023): `t3 thread show` has no environment flag, so the CLI that knows the thread
# is the one on its machine. One call per machine per look covers every open thread
# there. `watch`, `reconcile` and `wake` (through reconcile) read through it. It also
# holds the local reads (`wake`, `launch record`, the need threads) beside the remote one.
source "$(dirname "${BASH_SOURCE[0]}")/ssh.sh" || { printf '{"error":"cannot source lib/ssh.sh"}\n'; exit 2; }

# sa_json_line <output>: the last line of a command's output that opens a JSON object, the answer
# of a T3 CLI call (its migration warning is on stdout too) or of a script such as launch.sh, so
# `t3 thread start --json`'s thread id is `sa_json_line "$out" | jq -r '.threadId // empty'`.
sa_json_line() { grep '^{"' <<<"$1" | tail -1; }

# sa_bounded <seconds> <command>...: the command under GNU `timeout` (exit 124 when cut off). Where
# `timeout` is absent (default macOS, #1441) it runs unbounded, as the T3 reads did before.
sa_bounded() {
  if command -v timeout >/dev/null 2>&1; then timeout "$@"; else "${@:2}"; fi
}

# sa_thread_line <id> [<show flag>...]: a local thread's `t3 thread show --json` line, within 30
# seconds. Exit 3 when the CLI says the thread is no longer available (deleted), 1 when it
# cannot be read otherwise.
sa_thread_line() {
  local raw line
  if ! raw=$(sa_bounded 30 t3 thread show "$1" --json "${@:2}" 2>&1 </dev/null); then
    grep -q 'is no longer available' <<<"$raw" && return 3
    return 1
  fi
  line=$(sa_json_line "$raw")
  jq -e '(.thread | type) == "object"' <<<"$line" >/dev/null 2>&1 || return 1
  printf '%s\n' "$line"
}

# sa_thread_json <id>: a local thread's `.thread` object; exit 1 when it cannot be read.
sa_thread_json() {
  local line
  line=$(sa_thread_line "$1") || return 1
  jq -c '.thread' <<<"$line"
}

# sa_remote_read <fleet file> <entries>: one SSH call per machine holding one of the
# entries (a JSON array; those with no `environment_id` are skipped), found by its
# `environment_id` in the fleet file's `machines`, over that machine's `ssh` string
# (lib/ssh.sh). Sets $sa_remote_lines, {<thread id>: <the `t3 thread show --json`
# line>}, and $sa_remote_down, {<environment id>: {machine, reason, detail}}: reason
# `no-ssh` for an environment no fleet machine holds, or whose machine has no usable
# `ssh` string, `ssh` for a call that failed (`t3` missing on the machine included),
# `detail` its reason.
# A fleet file it cannot read holds no machine.
sa_remote_lines='{}' sa_remote_down='{}'
sa_remote_read() {
  local fleet=$1 envs env machine target ids cmd out err rc
  sa_remote_lines='{}' sa_remote_down='{}'
  envs=$(jq -c '[.[] | .environment_id // empty] | unique' <<<"$2")
  [ "$envs" != '[]' ] || return 0
  err=$(mktemp) || return 1
  trap 'rm -f "$err"; trap - RETURN' RETURN
  while IFS= read -r env; do
    # the machine is found by its environment alone, so a no-ssh outage still names its fleet key
    machine=$(jq -r --arg e "$env" 'first((.machines // {}) | to_entries[] | select(.value.environment_id == $e) | .key) // empty' "$fleet" 2>/dev/null </dev/null)
    target=$(jq -r --arg m "$machine" '.machines[$m].ssh | strings' "$fleet" 2>/dev/null </dev/null)
    if [ -z "$machine" ] || [ -z "$target" ] || ! sa_ssh_target_ok "$target"; then
      sa_remote_down=$(jq -c --arg e "$env" --arg m "$machine" '.[$e] = {machine: (if $m == "" then null else $m end), reason: "no-ssh", detail: null}' <<<"$sa_remote_down")
      continue
    fi
    ids=$(jq -r --arg e "$env" '.[] | select(.environment_id == $e) | .thread | @sh' <<<"$2" | tr '\n' ' ')
    # one line per thread, `<id>\t<its JSON line>`; the CLI's migration warning is on stdout, so the JSON line is picked out there.
    # A machine with no `t3` exits 127, a failed call (reason `ssh`), not a thread with no answer.
    cmd="command -v t3 >/dev/null || { echo 't3: command not found' >&2; exit 127; }; for t in $ids; do printf '%s\\t' \"\$t\"; t3 thread show \"\$t\" --json --messages 1 2>/dev/null | grep '^{\"' | tail -n 1 | tr -d '\\n'; echo; done"
    out=$(ssh "${sa_ssh_opts[@]}" "$target" "$cmd" 2>"$err" </dev/null); rc=$?
    if [ "$rc" -ne 0 ]; then
      sa_remote_down=$(jq -c --arg e "$env" --arg m "$machine" --arg d "$(sa_ssh_reason "$(cat "$err")")" '.[$e] = {machine: $m, reason: "ssh", detail: $d}' <<<"$sa_remote_down")
    else
      sa_remote_lines=$(jq -c --slurp --raw-input 'reduce (split("\n")[] | select(contains("\t")) | split("\t")) as [$t, $l] ({}; .[$t] = $l)' <<<"$out" \
        | jq -c --argjson s "$sa_remote_lines" '$s + .')
    fi
  done < <(jq -r '.[]' <<<"$envs")
}
