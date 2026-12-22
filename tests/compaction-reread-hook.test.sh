#!/usr/bin/env bash
# compaction-reread, ship-run's PreToolUse hook on Bash: after the session
# transcript's last compact boundary, a run-file.sh call is refused until the
# Run file and the reference the last flip before the boundary printed are both
# re-read, since a run compacted in-process skipped one of the two in 2 of 4
# live attempts with SKILL.md's prose rule alone (#1537).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

hook=$PWD/skills/ship-run/hooks/compaction-reread.sh
skill=$PWD/skills/ship-run
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
run_file=/s/ship/k/ship-7/run.md

# transcript <post-boundary tool inputs json array> [<pre-boundary tool result text>]:
# a run that flipped to phase 4 (its `read` reference/self-review.md), then was compacted.
transcript() {
  local f
  f=$(mktemp "$T/tr.XXXXXX")
  jq -cn --arg r "$run_file" '{type: "user", message: {content: [{type: "tool_result", content: ({run_file: $r, read: "reference/isolate.md"} | tojson)}]}}' > "$f"
  jq -cn --arg r "$run_file" '{type: "user", message: {content: [{type: "tool_result", content: [{type: "text", text: ({run_file: $r, opened: {read: "reference/self-review.md"}} | tojson)}]}]}}' >> "$f"
  [ -z "${2:-}" ] || jq -cn --arg t "$2" '{type: "user", message: {content: [{type: "tool_result", content: $t}]}}' >> "$f"
  jq -cn '{type: "system", subtype: "compact_boundary"}' >> "$f"
  jq -cn '{type: "attachment", attachment: {type: "invoked_skills", skills: [{name: "ship-run"}]}}' >> "$f"
  jq -c '.[] | {type: "assistant", message: {content: [{type: "tool_use", name: (if has("command") then "Bash" else "Read" end), input: .}]}}' <<<"$1" >> "$f"
  printf '%s' "$f"
}
# hook <transcript> [<command>]: the hook's exit code, its stderr in $T/err.
hook() {
  jq -n --arg t "$1" --arg c "${2:-.claude/skills/ship-run/scripts/run-file.sh next 5 --issue 7}" \
    '{hook_event_name: "PreToolUse", tool_name: "Bash", transcript_path: $t, tool_input: {command: $c}}' \
    | bash "$hook" 2>"$T/err" >/dev/null
  echo $?
}
both='[{"file_path": "/s/ship/k/ship-7/run.md"}, {"command": "sed -n 1,80p .claude/skills/ship-run/reference/self-review.md"}]'

check_rc "a run-file call after both re-reads passes" 0 "$(hook "$(transcript "$both")")"
check_rc "a run-file call after neither is refused" 2 "$(hook "$(transcript '[]')")"
check "the refusal names the Run file and the skill's own copy of the reference" "  $run_file
  $skill/reference/self-review.md" "$(grep '^  ' "$T/err")"
check "and prints nothing else, so the held command and its next step lead the message" 3 "$(wc -l < "$T/err")"
check_rc "the Run file alone is refused" 2 "$(hook "$(transcript '[{"file_path": "/s/ship/k/ship-7/run.md"}]')")"
check "and names only the reference" "  $skill/reference/self-review.md" "$(grep '^  ' "$T/err")"
check_rc "the reference alone is refused" 2 "$(hook "$(transcript '[{"file_path": "/c/.claude/skills/ship-run/reference/self-review.md"}]')")"
check "and names only the Run file" "  $run_file" "$(grep '^  ' "$T/err")"
check_rc "an earlier flip's reference does not count" 2 \
  "$(hook "$(transcript '[{"file_path": "/s/ship/k/ship-7/run.md"}, {"file_path": "/c/ship-run/reference/isolate.md"}]')")"
check_rc "a Bash command that only names the records does not count" 2 \
  "$(hook "$(transcript '[{"command": "echo /s/ship/k/ship-7/run.md ship-run/reference/self-review.md"}]')")"
check_rc "the Run file re-attached by the compaction counts" 0 \
  "$(t=$(transcript '[{"file_path": "/c/ship-run/reference/self-review.md"}]'); sed -i "/invoked_skills/a $(jq -cn --arg f "$run_file" '{type: "attachment", attachment: {type: "file", filename: $f, content: "x"}}')" "$t"; hook "$t")"
check_rc "a read before the boundary does not count" 2 \
  "$(t=$(transcript '[]'); sed -i '1i {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/s/ship/k/ship-7/run.md"}}]}}' "$t"; hook "$t")"
check_rc "a second compaction asks again" 2 \
  "$(t=$(transcript "$both"); printf '%s\n' '{"type":"system","subtype":"compact_boundary"}' >> "$t"; hook "$t")"
check_rc "a command that is not run-file passes" 0 "$(hook "$(transcript '[]')" "git status")"
check_rc "a command that only names run-file.sh as an argument passes" 0 \
  "$(hook "$(transcript '[]')" "sed -n 1,80p skills/ship-run/scripts/run-file.sh")"
check_rc "and a git add of it passes" 0 "$(hook "$(transcript '[]')" "git add skills/ship-run/scripts/run-file.sh")"
check_rc "a lone run-file tasks call passes: it only answers what to read" 0 \
  "$(hook "$(transcript '[]')" ".claude/skills/ship-run/scripts/run-file.sh tasks --issue 7")"
for c in 'run-file.sh tasks --issue 7; run-file.sh next 5 --issue 7' 'run-file.sh tasks --issue 7 | run-file.sh next 5' \
  $'run-file.sh tasks --issue 7\nrun-file.sh next 5' $'run-file.sh tasks\nrun-file.sh next 5' $'cat\nrun-file.sh next 5' 'run-file.sh tasks --issue 7 > x' 'run-file.sh note tasks x --issue 7' \
  'run-file.sh summary --issue 7' 'bash skills/ship-run/scripts/run-file.sh next 5 --issue 7' 'S=/x; R=$S/run-file.sh; $R next 5 --issue 7' \
  '"$S/run-file.sh" next 5' 'X=1 run-file.sh next 5' 'env A=1 x/run-file.sh next 5' 'cat x; run-file.sh next 5' \
  'ls x || run-file.sh next 5' 'cat x | bash run-file.sh next 5' 'cat $(run-file.sh next 5)' 'cat `run-file.sh next 5`' 'cat <(run-file.sh next 5)' 'cat x >(run-file.sh next 5)'; do
  check_rc "a run-file call held: $c" 2 "$(hook "$(transcript '[]')" "$c")"
done
check_rc "a grep line holding a run_file and read is no flip" 2 \
  "$(hook "$(transcript '[]' 'tests/x.test.sh:12:  {"run_file": "/s/decoy/run.md", "read": "reference/verify.md"}')")"
check "and the refusal still names the real Run file and reference" "  $run_file
  $skill/reference/self-review.md" "$(grep '^  ' "$T/err")"
check_rc "a JSONL fixture line nesting a run_file and read is no flip" 2 \
  "$(hook "$(transcript '[]' '{"type":"user","message":{"x":{"run_file":"/s/decoy/run.md","read":"reference/verify.md"}}}')")"
check "and the refusal still names the real records" "  $run_file
  $skill/reference/self-review.md" "$(grep '^  ' "$T/err")"
check_rc "a flip whose result the runtime appended a note to still counts" 2 \
  "$(hook "$(transcript '[{"file_path": "/s/ship/k/ship-7/run.md"}, {"file_path": "/c/ship-run/reference/self-review.md"}]' "$(jq -cn '{run_file: "/s/ship/k/ship-7/run.md", read: "reference/verify.md"}')
[This command modified 1 file you've previously read]")")"
check_rc "a transcript with no boundary passes" 0 "$(t=$(transcript '[]'); sed -i '/compact_boundary/d' "$t"; hook "$t")"
check_rc "a boundary before any Run file was written passes" 0 "$(t=$(transcript '[]'); sed -i '1,2d' "$t"; hook "$t")"
check_rc "a missing transcript passes" 0 "$(hook "$T/nope.jsonl")"
# A state folder holding regex metacharacters: the path is matched as text.
ref='{"command": "cat .claude/skills/ship-run/reference/self-review.md"}'
check_rc "a Bash re-read of a Run file under a state path like s(t)a+te passes" 0 \
  "$(run_file='/s/s(t)a+te/ship-7/run.md'; hook "$(transcript "[{\"command\": \"cat '$run_file'\"}, $ref]")")"
check_rc "and a read of a path its regex would match does not count" 2 \
  "$(run_file='/s/s(t)a+te/ship-7/run.md'; hook "$(transcript "[{\"command\": \"cat /s/staate/ship-7/run.md\"}, $ref]")")"
check_rc "a re-read of a Run file under a state path holding a quote and a backslash passes" 0 \
  "$(run_file='/s/q"b\k/ship-7/run.md'; hook "$(transcript "$(jq -cn --arg f "$run_file" --argjson r "$ref" '[{file_path: $f}, $r]')")")"

# SKILL.md's frontmatter wires only the merge-form guard, which runs this hook first.
hook=$PWD/skills/ship-run/hooks/merge-form-guard.sh
check_rc "the merge-form guard refuses a run-file call after neither re-read" 2 "$(hook "$(transcript '[]')")"
check "and its refusal names both records" "  $run_file
  $skill/reference/self-review.md" "$(grep '^  ' "$T/err")"
check_rc "and passes it after both" 0 "$(hook "$(transcript "$both")")"

finish
