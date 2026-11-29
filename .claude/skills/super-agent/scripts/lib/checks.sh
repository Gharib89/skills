# The recurring check's read-only allow-list, sourced by _lib.sh: `ledger check`
# refuses a command off it, and `checks.sh` re-tests each command before it runs
# one, so a hand-edited ledger runs nothing the list does not admit. A check's
# command runs with no shell (no pipe, redirect or expansion), so the list judges
# the argv alone.

# sa_check_cmd_ok <argv>...: true when the command is on the list. Any arguments
# for the plain readers; a read verb for gh; for systemctl a read verb on unit
# names, its only flags `--no-pager` and `--property=`, so no `-H` or `-M` takes
# it to another machine; for curl, only the flags -s -S -f -L -I (in any
# cluster), `--max-time <seconds>` and http(s) URLs;
# `machine-check <machine> <check> ...`, which machine-check.sh holds read-only.
sa_check_cmd_ok() {
  local a
  [ $# -gt 0 ] || return 1
  case $1 in
    df|du|free|uptime|cat|wc|stat|pgrep) return 0 ;;
    machine-check) [ $# -ge 3 ] ;;
    systemctl) shift; [ "${1:-}" != --user ] || shift
      case ${1:-} in is-active|is-failed|status|show) shift ;; *) return 1 ;; esac
      for a in "$@"; do case $a in --no-pager|--property=*) ;; -*) return 1 ;; esac; done ;;
    gh) case "${2:-} ${3:-}" in
        "pr view"*|"pr checks"*|"pr list"*|"issue view"*|"issue list"*|"run view"*|"run list"*|"release view"*|"release list"*) return 0 ;;
        *) return 1 ;;
      esac ;;
    curl) shift # checks.sh runs it under timeout 60, so --max-time is optional
      while [ $# -gt 0 ]; do
        a=$1; shift
        case $a in
          http://*|https://*) ;;
          --max-time) case ${1:-} in ''|*[!0-9]*) return 1 ;; esac; shift ;;
          -*) [[ $a =~ ^-[sSfLI]+$ ]] || return 1 ;;
          *) return 1 ;;
        esac
      done ;;
    *) return 1 ;;
  esac
}
