# The recurring checks' arms of `ledger`, `check` and `uncheck`, sourced by it. They
# read the caller's $usage and $ledger, which `ledger.sh` sets. A check lives in the
# ledger's `checks` map, never in `entries`, so no thread reader sees it and it takes
# no slot.

# shellcheck disable=SC2154  # usage and ledger come from ledger.sh

ledger_checks() {
  local cmd=$1 slug key every='' cond='' value=null ends='' now expires had
  shift
  case $cmd in
  check)
    slug=${1:-}; [ $# -gt 0 ] && shift
    sa_task_slug_ok "$slug" || sa_tooling "$usage"
    while [ $# -gt 0 ] && [ "$1" != -- ]; do
      case $1 in
        --every) sa_flag_value "$usage" "${2:-}"; every=$2; shift ;;
        --changed) cond=changed ;;
        --above|--below) sa_flag_value "$usage" "${2:-}"; cond=${1#--}
          value=$(jq -cn --arg v "$2" '$v | tonumber' 2>/dev/null) || sa_tooling "--$cond takes a number, not '$2'"; shift ;;
        --once) ends=first-fire ;;
        --keep) ends=dropped ;;
        *) sa_tooling "$usage" ;;
      esac
      shift
    done
    [ "${1:-}" = -- ] && [ $# -ge 2 ] && [ -n "$cond" ] && [ -n "$ends" ] || sa_tooling "$usage"
    shift
    case $every in ''|*[!0-9]*) sa_tooling "--every takes whole minutes, not '$every'" ;; esac
    [ "$every" -ge 5 ] || sa_tooling "--every is at least 5 minutes, the wake timer's tick"
    sa_check_cmd_ok "$@" || sa_tooling "not on the recurring check's read-only allow-list: $*"
    [ "$1" != machine-check ] || [ "$cond" != changed ] || sa_tooling "a machine check takes --above or --below"
    key=check:$slug now=$(sa_now_s)
    expires=null
    [ "$ends" = first-fire ] || expires=$((now + 30 * 86400))
    sa_update "$ledger" '.checks[$k] = {key: $k, kind: "check", command: $c, every: $e,
        condition: ({kind: $cond} + (if $v == null then {} else {value: $v} end)), ends: $ends,
        created_at: ($now | todate), expires: (if $x == null then null else $x | todate end),
        last_run: null, hash: null, crossed: false, failed: false}' \
      --arg k "$key" --argjson c "$(printf '%s\0' "$@" | jq -Rsc 'split("\u0000")[:-1]')" --argjson e "$every" --arg cond "$cond" \
      --argjson v "$value" --arg ends "$ends" --argjson now "$now" --argjson x "$expires"
    jq -c --arg l "$ledger" --arg k "$key" '{ledger: $l, key: $k, entry: .checks[$k]}' <<<"$doc" ;;
  uncheck)
    [ $# -eq 1 ] || sa_tooling "$usage"
    key=check:${1#check:}
    sa_lock "$ledger"; sa_read "$ledger"
    had=$(jq --arg k "$key" '(.checks // {}) | has($k)' <<<"$doc")
    [ "$had" = true ] || sa_fail "$key is not in the ledger"
    sa_update "$ledger" 'del(.checks[$k])' --arg k "$key"
    jq -cn --arg k "$key" '{key: $k, removed: true}' ;;
  esac
}
