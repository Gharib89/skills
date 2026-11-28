#!/usr/bin/env bash
# The observe hook: a PreToolUse hook that logs each changing call the super agent
# makes in a flagged turn, and passes it: nothing is refused. A turn is flagged when
# `question-flag.jsonl` holds a `flag` line for the call's `prompt_id`, which the
# hook input carries and equals the id of the prompt that started the turn (measured
# 2026-11-23, #1353), so the two hooks share no flag file and the next turn is never
# flagged. A changing call is on a named list: the T3 calls that launch, send to,
# interrupt, organize, configure, schedule, delete a schedule or link a PR; the acting
# scripts (`launch.sh`, `claim.sh`, `worktree.sh remove`, `merge.sh`,
# `cleanup.sh`, `intake.sh`, `handover.sh`) and `ledger.sh`'s write verbs
# other than `need`; the `gh` and `git` verbs that write (the patterns
# `lib/changing.sh` shares with the scorecard); Edit, Write, MultiEdit and
# NotebookEdit. A machine check is none. Each one appends `{at, event:
# "changing", prompt_id, tool, call}` to the log, `call` cut at 300 characters.
# It also logs each call of the ask-first list (SKILL.md), in any turn, as
# `{at, event: "ask-first", prompt_id, class, tool, call, before}`. The classes, read
# by `lib/changing.sh` with quoted text emptied: `issue` (`gh issue close` or `reopen`,
# `gh issue edit` with a label flag, a `gh api` call setting an issue's `state` or
# labels, `set_issue_state`), `thread` (an interrupt; a relaunch is not logged, since
# the hook cannot tell it from the stall ladder's own rethread, which is exempt), `fleet` (`fleet.sh pin`, `unpin` or `slots`), and `fix`, any
# other changing call of a flagged turn. `before` says what the ledger (--ledger) held
# for the call's subject before it: `standing` (closing a spec parent in
# `parents_offered`), `cleared-need` (an `ask-first` need `unneed` cleared), `ruling` (a live
# ruling's text or allow list) or null. A subject is a ticket, matched as the same key
# (`owner/name#n`, or the same `#n` where the call names no repo), or, for a thread or
# a fleet change, the thread id or the verb with its first argument, matched as text.
# A hook cannot tell a call the owner gave in plain words from one nobody asked for,
# so nothing is refused; an unreadable ledger leaves `before` null. A
# hook that cannot judge (no `jq`, input that is no tool call, a call it cannot
# classify) allows the call and logs `unjudged`. Written by `setup.sh --write` and every
# handover into the super agent folder's generated settings.
#
#   observe [--ledger <file>]      (the PreToolUse JSON on stdin)
#
# contract: bare-run
# stdout: nothing
# exit: 0 always but a usage error, which the generated entry swallows (`|| true`):
#       a PreToolUse hook's exit 2 refuses the call
set -uo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$here/lib/hook-log.sh" || exit 0
log=$(sa_hook_log_file question-flag "$@")
unjudged() { sa_hook_log "$log" unjudged "$1"; exit 0; }

command -v jq >/dev/null 2>&1 || unjudged "no jq"
source "$here/_lib.sh" || unjudged "cannot source _lib.sh"
usage='usage: observe [--ledger <file>]'
sa_help "$usage" "$@"
ledger=${XDG_STATE_HOME:-$HOME/.local/state}/super-agent/ledger.json
while [ $# -gt 0 ]; do
  case $1 in
    --ledger) sa_flag_value "$usage" "${2:-}"; ledger=$2 ;;
    *) sa_tooling "$usage" ;;
  esac
  shift 2
done
input=$(cat)
head=$(jq -er 'if type == "object" and (.prompt_id | type) == "string" and (.tool_name | type) == "string" then "\(.prompt_id) \(.tool_name)" else error("no prompt_id and tool_name") end' <<<"$input" 2>/dev/null) \
  || unjudged "the hook input is no tool call with a prompt_id"
id=${head%% *} tool=${head#* }
# The turn is flagged only if the prompt hook logged its id.
flagged=false
[ -f "$log" ] && grep -qF -- "\"event\":\"flag\",\"prompt_id\":\"$id\"" "$log" 2>/dev/null && flagged=true
# Most calls of an unflagged turn end here, before the ledger is read.
case $tool in
  Bash) [ "$flagged" = true ] || jq -e "$sa_jq_changing"'.tool_input.command // "" | ask_first_issue or ask_first_thread or ask_first_fleet' \
    <<<"$input" >/dev/null 2>&1 || exit 0 ;;
  mcp__t3-code__set_issue_state|mcp__t3-code__t3_thread_interrupt) ;;
  *) [ "$flagged" = true ] || exit 0 ;;
esac
doc=$(jq -c 'select(type == "object")' "$ledger" 2>/dev/null) || doc=''
[ -n "$doc" ] || doc='{}'

lines=$(jq -c --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg id "$id" --arg tool "$tool" --argjson flagged "$flagged" \
  --argjson doc "$doc" --arg today "$(date -u +%Y-%m-%d)" "$sa_jq_norm$sa_jq_changing$sa_jq_live"'
  def question_bash: [ledger_write(ledger_verbs - ["need"])] + acting_scripts + host_writes | join("|");
  def question_tools: ["Edit", "Write", "MultiEdit", "NotebookEdit", "mcp__t3-code__t3_thread_launch",
    "mcp__t3-code__create_threads", "mcp__t3-code__delegate_task", "mcp__t3-code__t3_thread_send",
    "mcp__t3-code__t3_thread_send_attachments", "mcp__t3-code__t3_thread_interrupt", "mcp__t3-code__schedule_task",
    "mcp__t3-code__run_scheduled_task_now", "mcp__t3-code__t3_thread_organize", "mcp__t3-code__t3_thread_configure",
    "mcp__t3-code__delete_scheduled_task", "mcp__t3-code__link_pull_request"];
  # The tickets a text names, `owner/name#n`, `name#n` or `#n`.
  def tickets: [scan("[A-Za-z0-9_.-]*(?:/[A-Za-z0-9_.-]+)?#[0-9]+")];
  (.tool_input // {}) as $in | ($in.command // "") as $cmd
  | (($cmd | ask_first_issue) or $tool == "mcp__t3-code__set_issue_state") as $issue
  | ($tool == "mcp__t3-code__t3_thread_interrupt" or ($cmd | ask_first_thread)) as $thread
  | ($cmd | ask_first_fleet) as $fleet
  | (($tool | IN(question_tools[])) or ($tool == "Bash" and ($cmd | test(question_bash)))) as $changing
  | (if $issue then "issue" elif $thread then "thread" elif $fleet then "fleet" elif $flagged and $changing then "fix" else null end) as $class
  | ($cmd | if . == "" then ($in | tojson) else . end) as $text
  # The text the subject is read from: the texts the command runs, so the repo and thread of a
  # wrapped call are read without the quotes around it.
  | (if $cmd == "" then $text else $cmd | run_texts | join("\n") end) as $read
  # What the call is about. Keys: each issue as `owner/name#n` (its repo from `--repo`, `-R`
  # or the `repos/<owner>/<name>/` path) or a bare `#n`, and an interrupted thread entry key.
  # Words: the thread id and the fleet verb with its first argument (`pin acme/widgets`).
  | ($read | (capture("(?:--repo|-R)[ =](?<r>[^\\s/]+/[^\\s/#]+)") // capture("repos/(?<r>[^/\\s]+/[^/\\s]+)/issues/")).r // "") as $repo
  | (if $thread then [($in.threadId // ($read | capture("interrupt\\s+(?<t>\\S+)").t)) // empty] else [] end) as $tid
  | ([$read | scan("(?:issues/|" + gh("issue") + "\\w+" + gh_flags + "\\s+|\"number\":)([0-9]+)") | $repo + "#" + .[0]]
     + [($doc.entries // {})[] | select(.thread | IN($tid[])) | .key]) as $keys
  | ($tid + (if $fleet then [$read | capture("\\s(?<v>pin|unpin|slots)\\s+(?<a>\\S+)") | "\(.v) \(.a)"] else [] end)) as $words
  # A key names a subject when it is the same ticket: the same normalised key, or, where
  # one side leaves out the owner or the whole repo (`widgets#5`, `#5`), the same number
  # and what repo it does name. A word is matched as text.
  | def part_of($k): . as $p | if startswith("#") then $k | endswith($p) elif contains("/") then false else $k | endswith("/" + $p) end;
    def same($a; $b): ($a | norm_repo) as $x | ($b | norm_repo) as $y
      | $x == $y or ($x | part_of($y)) or ($y | part_of($x));
    def is_subject: . as $k | any($keys[]; same($k; .));
    def names: . as $s | (any($s | tickets[]; is_subject)) or any($words[]; . as $w | $s | contains($w));
  (if $class == null then empty
   elif $class == "issue" and any(($doc.parents_offered // [])[]; is_subject) then "standing"
   elif any(($doc.cleared_needs // [])[]; .reason == "ask-first" and ((.key | is_subject) or (.action // "" | names))) then "cleared-need"
   elif any(($doc.rulings // [])[]; live($today) and (([.text] + (.allow // [])) | join(" ") | names)) then "ruling"
   else null end) as $before
  | (if $flagged and $changing then {at: $at, event: "changing", prompt_id: $id, tool: $tool, call: ($text | .[0:300])} else empty end),
    (if $class == null then empty
     else {at: $at, event: "ask-first", prompt_id: $id, class: $class, tool: $tool, call: ($text | .[0:300]), before: $before} end)' <<<"$input" 2>/dev/null) \
  || unjudged "cannot classify the call"
[ -z "$lines" ] || printf '%s\n' "$lines" >> "$log" 2>/dev/null || unjudged "cannot write the log"
exit 0
