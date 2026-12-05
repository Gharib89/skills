#!/usr/bin/env bash
# compaction-reread: ship-run's PreToolUse check on shell calls, run by
# hooks/merge-form-guard.sh before its own. After a context summary,
# SKILL.md has a run read its Run file and the reference its last flip printed;
# with that prose alone, a run compacted in-process skipped one of the two in 2
# of 4 live attempts (#1537). So once the session transcript holds a compact
# boundary, a `run-file.sh` call is refused until both are read after the last
# one, by a tool call or the compaction re-attaching the Run file (hooks/reread.jq
# says what counts). A Codex transcript holds no compact boundary, so there it
passes every call.
#
# stdin: the hook's JSON ({transcript_path, tool_input: {command}}).
# Exit 0 lets the call through: any command but run-file.sh, a transcript with
# no boundary or no Run file printed before its last one, and any failure of the
# script's own, so the hook never blocks on its error. Exit 2 refuses, naming on
# stderr each record still unread, the reference by this skill's own copy.
set -uo pipefail
input=$(cat) || exit 0
case $input in *run-file.sh*) ;; *) exit 0 ;; esac
command -v jq >/dev/null 2>&1 || exit 0
cmd=$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null) || exit 0
case $cmd in *run-file.sh*) ;; *) exit 0 ;; esac
transcript=$(jq -r '.transcript_path // empty' <<<"$input" 2>/dev/null) || exit 0
[ -f "$transcript" ] && grep -q compact_boundary "$transcript" || exit 0
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 0
unread=$(jq -rs -L "$here" --arg skill "${here%/hooks}" 'include "reread";
  (boundaries | last) as $b | select($b != null)
  | run_file_before($b) as $run | select($run != null)
  | flip_read_before($b) as $ref
  | (if read_after($run; $b) or attached_after($run; $b) then empty else $run end),
    (if $ref == null or read_after("ship-run/" + $ref; $b) then empty else "\($skill)/\($ref)" end)' \
  "$transcript" 2>/dev/null) || exit 0
[ -n "$unread" ] || exit 0
{
  echo 'ship-run: this session was compacted. Read each record below before the next run-file call, as SKILL.md says after a context summary:'
  sed 's/^/  /' <<<"$unread"
} >&2
exit 2
