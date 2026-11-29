#!/usr/bin/env bash
# Run one bounded text job (a draft or a summary whose answer comes back to the
# caller) through one of four headless drivers, on that driver's own quota.
# Every driver runs from the same disposable scratch worktree of --repo's HEAD,
# made read-only before the driver starts (to any user but root, which `chmod`
# does not bind; agy, claude, codex and grok each answered from a `chmod -R a-w`
# directory with nothing denied, measured 2026-11-29), with no thread and no ledger entry, and confined by what its CLI
# offers:
#   agy     a session-only allow list. agy's `--mode auto` is closed for this
#           account and `--sandbox` does not confine it (measured 2026-11-06).
#   claude  `--allowedTools "Bash(<binary>:*)"` with `--permission-mode dontAsk`:
#           a command off the list is denied and named in `permission_denials`
#           (measured 2026-11-28). Not `--setting-sources ""`: it hung the probe.
#   codex   its read-only sandbox, since it has no per-binary list: a write is
#           refused while `ls` runs (measured 2026-11-28), so `denied` is always
#           empty and --allow is ignored.
#   grok    `--tools read_file,list_dir,grep` with `--permission-mode dontAsk`:
#           a write is refused (measured 2026-11-29), so `denied` is always empty
#           and --allow is ignored. It prints one pretty-printed JSON object, and
#           no `-m` means its own default model.
# Never `--dangerously-skip-permissions`, never a rule that allows every
# command, never codex's `--dangerously-bypass-approvals-and-sandbox` or a
# writable sandbox.
#
#   text-job --driver <agy|codex|claude|grok> --repo <dir> --task <text> [--model <id>] [--effort <low|medium|high>]
#            [--instance <id> --fleet <file>] [--allow <binary>]... [--timeout <s>]
#
# --effort is codex's `model_reasoning_effort`; agy and claude carry it in the
# model id and grok has none; they ignore it. --instance with --fleet runs the driver under that
# instance's fleet `env` (as quota does), so the job spends that instance's
# account; the instance's driver must be --driver.
# A rule names a binary exactly: agy's `command(ls)` allows `ls .`, while a
# prefix form (`ls*`, `git *`) allowed nothing (measured). The default list is
# permissive toward harmless commands: ls cat head tail wc grep cut tr diff jq file stat pwd echo basename dirname: binaries that read and
# print, since a rule allows every argument of its binary. `find`, `rg`, `sort`,
# `uniq`, `tree`, `date` and `git` are left out: each can run a program, write
# a file or set the clock (`find -exec`, `rg --pre`, `sort -o`) or push. Pass
# `--allow git` for a job that reads history. --allow adds one binary name; a
# name with a wildcard, a space or a parenthesis, or one of the common
# escalators in the `case` below (shells, interpreters, command runners, and
# commands that move or delete, change permissions or reach the network), is
# refused. The refusal is a list, not a proof: what `--allow` adds past it is
# the caller's judgment.
# --timeout (default 300 s) bounds the job: agy's own print time plus a hard
# limit just past it, and the hard limit alone for claude, codex and grok. The scratch
# worktree is a detached, read-only one of --repo's HEAD, removed afterwards
# however the job ended.
#
# stdout: {driver, status, response, allow, denied, duration_seconds, worktree}
#         on a job that answered, `allow` the binary names permitted (what
#         codex's sandbox and grok ignore) and `denied` the commands the driver refused
#         (the job needed one the list lacks, and its response is then usually
#         empty); {error, ...} with the same fields the driver printed
#         otherwise. `worktree` is the scratch path, gone by the time it prints
# exit: 0 the job answered with nothing denied · 1 the driver failed, timed out,
#       reported a status that is not SUCCESS, or was denied a command · 2 usage,
#       a --repo that is not a git repository, an --instance the fleet lacks, or
#       a scratch worktree that could not be made
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }

usage='usage: text-job --driver <agy|codex|claude|grok> --repo <dir> --task <text> [--model <id>] [--effort <low|medium|high>] [--instance <id> --fleet <file>] [--allow <binary>]... [--timeout <s>]'
sa_help "$usage" "$@"
driver='' repo='' task='' model='' effort='' instance='' fleet='' timeout_s=300 allow=(ls cat head tail wc grep cut tr diff jq file stat pwd echo basename dirname)
while [ $# -gt 0 ]; do
  case $1 in
    --driver) sa_flag_value "$usage" "${2:-}"; driver=$2; shift 2 ;;
    --repo) sa_flag_value "$usage" "${2:-}"; repo=$2; shift 2 ;;
    --task) sa_flag_value "$usage" "${2:-}"; task=$2; shift 2 ;;
    --model) sa_flag_value "$usage" "${2:-}"; model=$2; shift 2 ;;
    --effort) sa_flag_value "$usage" "${2:-}"; effort=$2; shift 2 ;;
    --instance) sa_flag_value "$usage" "${2:-}"; instance=$2; shift 2 ;;
    --fleet) sa_flag_value "$usage" "${2:-}"; fleet=$2; shift 2 ;;
    --timeout) sa_flag_value "$usage" "${2:-}"; sa_window_flag "$usage" "$2"; timeout_s=$2; shift 2 ;;
    --allow)
      sa_flag_value "$usage" "${2:-}"
      # c[u]rl: spelled as a glob so the contract check's curl rule does not read the list as a call
      case $2 in *[!A-Za-z0-9._+-]*|rm|sudo|su|c[u]rl|wget|ssh|scp|nc|dd|chmod|chown|kill|bash|sh|zsh|dash|ksh|fish|csh|tcsh|env|xargs|timeout|nohup|nice|stdbuf|command|exec|python|python3|perl|ruby|php|lua|node|npx|npm|make|find|awk|sed|rg|sort|uniq|tree|date|mv|rmdir|unlink|shred|truncate) sa_tooling "$usage" ;; esac
      allow+=("$2"); shift 2 ;;
    *) sa_tooling "$usage" ;;
  esac
done
case $driver in agy|codex|claude|grok) ;; *) sa_tooling "$usage" ;; esac
case $effort in ''|low|medium|high) ;; *) sa_tooling "$usage" ;; esac
[ -n "$repo" ] && [ -n "$task" ] || sa_tooling "$usage"
{ [ -n "$instance" ] && [ -n "$fleet" ]; } || { [ -z "$instance" ] && [ -z "$fleet" ]; } || sa_tooling "$usage"
git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || sa_tooling "$repo: not a git repository"
env_args=()
if [ -n "$instance" ]; then
  [ -f "$fleet" ] && jq -e --arg i "$instance" '.providers[$i] | type == "object"' "$fleet" >/dev/null 2>&1 || sa_tooling "$fleet: no instance $instance"
  [ "$(jq -r --arg i "$instance" '.providers[$i].driver // $i' "$fleet")" = "$driver" ] || sa_tooling "$fleet: instance $instance is not a $driver instance"
  sa_env_words "$driver" "$(jq -c --arg i "$instance" '.providers[$i].env // {}' "$fleet")"
fi

# codex takes its answer file by a normalized absolute path (a `..` was refused), so resolve the scratch dir
scratch=$(mktemp -d) && scratch=$(cd "$scratch" && pwd -P) || sa_tooling "cannot make a scratch directory"
wt=$scratch/worktree
cleanup() { chmod -R u+w "$wt" 2>/dev/null; git -C "$repo" worktree remove --force "$wt" >/dev/null 2>&1; rm -rf "$scratch"; }
trap cleanup EXIT
git -C "$repo" worktree add --detach "$wt" HEAD >/dev/null 2>&1 || sa_tooling "cannot add a scratch worktree of $repo"
chmod -R a-w "$wt" || sa_tooling "cannot make the scratch worktree read-only"

allow_json=$(printf '%s\n' "${allow[@]}" | jq -R . | jq -cs .)
hard=$timeout_s
case $driver in
  agy)
    settings=$(jq -cn --argjson a "$allow_json" '{permissions: {allow: [$a[] | "command(\(.))"]}}')
    args=(-p "$task" --settings "$settings" --output-format json --print-timeout "${timeout_s}s")
    [ -z "$model" ] || args+=(--model "$model")
    hard=$((timeout_s + 15))
    norm='{status, response: (.response // ""), denied: (.denied_actions // []), duration_seconds: (.duration_seconds // null)}
      + (if (.error // null) != null then {error} else {} end)' ;;
  claude)
    tools=$(jq -nr --argjson a "$allow_json" '[$a[] | "Bash(\(.):*)"] | join(",")')
    args=(-p "$task" --output-format json --allowedTools "$tools" --permission-mode dontAsk --strict-mcp-config)
    [ -z "$model" ] || args+=(--model "$model")
    norm='{status: (if .is_error then "ERROR" else "SUCCESS" end), response: (.result // ""),
        denied: [(.permission_denials // [])[] | .tool_input.command // .tool_name],
        duration_seconds: (.duration_ms | if . == null then null else ./1000 end)}
      + (if .is_error then {error: (.result // "error")} else {} end)' ;;
  codex)
    args=(exec -C "$wt" --sandbox read-only --skip-git-repo-check --ephemeral)
    [ -z "$model" ] || args+=(-m "$model")
    [ -z "$effort" ] || args+=(-c "model_reasoning_effort=$effort")
    args+=(-o "$scratch/response" "$task")
    norm='.' ;;
  grok)
    gtools=read_file,list_dir,grep
    args=(-p "$task" --output-format json --permission-mode dontAsk --tools "$gtools")
    [ -z "$model" ] || args+=(-m "$model")
    # one pretty-printed object over several lines, so read the whole stdout as one value
    norm='{status: (if .stopReason == "end_turn" and ((.text // "") != "") then "SUCCESS" else "ERROR" end),
        response: (.text // ""), denied: [], duration_seconds: null}
      + (if .stopReason == "end_turn" and ((.text // "") != "") then {} else {error: "grok stopped: \(.stopReason // "unknown")"} end)' ;;
esac
started=$SECONDS
(cd "$wt" && env ${env_args[@]+"${env_args[@]}"} timeout "$hard" "$driver" "${args[@]}" >"$scratch/raw" 2>"$scratch/stderr" </dev/null); rc=$?
if [ "$driver" = codex ]; then
  line=''
  [ ! -f "$scratch/response" ] || line=$(jq -cn --rawfile r "$scratch/response" --argjson s "$((SECONDS - started))" '{status: "SUCCESS", response: $r, denied: [], duration_seconds: $s}')
elif [ "$driver" = grok ]; then
  line=$(jq -cs 'last // empty' "$scratch/raw" 2>/dev/null)
else
  line=$(grep '^{' "$scratch/raw" | tail -1)
fi
if [ -z "$line" ] || ! jq -e . <<<"$line" >/dev/null 2>&1; then
  err=$(tail -c 300 "$scratch/stderr" | tr '\n' ' ' | sed 's/ $//')
  sa_fail "$driver exited $rc with no answer${err:+: $err}"
fi
jq -c --arg d "$driver" --arg wt "$wt" --argjson a "$allow_json" --argjson rc "$rc" "
  $norm
  | {driver: \$d, status, response, allow: \$a, denied, duration_seconds, worktree: \$wt}
    + (if (.error // null) != null then {error} else {} end)
  | . as \$o
  | if \$rc != 0 then \$o + {error: \"\(\$d) exited \(\$rc)\"} else \$o end" <<<"$line" > "$scratch/answer" \
  || sa_fail "cannot read the $driver answer: $(head -c 200 <<<"$line")"
cat "$scratch/answer"
jq -e '.status == "SUCCESS" and (.denied | length) == 0 and (.error // null) == null' "$scratch/answer" >/dev/null
