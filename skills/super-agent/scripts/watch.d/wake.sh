# `--wake <thread>`, sourced by `watch` before it parses its flags: the watch runs as a
# child with the other flags, and an answer that names an event sends that thread the
# watcher's wake line (`Watcher: <event> on <key>. Run the wake command.`) before it is
# printed. The wake command starts the watcher detached, so its exit wakes no turn by
# itself. Without --wake it returns and the watch runs as usual.

# shellcheck disable=SC2154  # usage comes from watch.sh
# watch_wake <script> <flags>...: with --wake, run the watch, send the line, and exit with its code
watch_wake() {
  local self=$1 i j wake out rc line ev
  shift
  for ((i = 1; i <= $#; i++)); do
    [ "${!i}" = --wake ] || continue
    j=$((i + 1)); wake=${!j:-}
    [ -n "$wake" ] || sa_tooling "$usage"
    out=$(bash "$self" "${@:1:i-1}" "${@:j+1}"); rc=$?
    line=$(grep '^{"' <<<"$out" | head -1)
    ev=$(jq -r '.event // empty' <<<"$line" 2>/dev/null)
    [ -z "$ev" ] || t3 thread send "$wake" "Watcher: $ev on $(jq -r '.key // .machine // "a machine"' <<<"$line"). Run the wake command." \
      >/dev/null 2>&1 </dev/null
    printf '%s\n' "$out"
    exit "$rc"
  done
}
