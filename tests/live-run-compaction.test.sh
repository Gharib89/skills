#!/usr/bin/env bash
# scripts/live-run-checks.sh --compaction: a run cut mid-run, compacted and
# continued, judged from its transcript after the boundary.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/live-run-checks-lib.sh

# --compaction: a run cut mid-run, compacted, then continued. The happy path's
# checks hold, and after the transcript's last compact boundary the run reads
# its Run file and the reference the last flip before the boundary named.
transcript() { # <post-boundary tool inputs json array>
  local f
  f=$(mktemp "$T/tr.XXXXXX")
  jq -cn '{type: "user", message: {content: [{type: "tool_result", content: "{\"read\":\"reference/isolate.md\"}"}]}}' > "$f"
  jq -cn '{type: "user", message: {content: [{type: "tool_result", content: [{type: "text", text: "{\"run_file\":\"x\",\"read\":\"reference/implement.md\"}"}]}]}}' >> "$f"
  jq -cn '{type: "system", subtype: "compact_boundary"}' >> "$f"
  # What an in-process compaction re-injects: the invoked skill (#1532).
  jq -cn '{type: "attachment", attachment: {type: "invoked_skills", skills: [{name: "ship-run"}]}}' >> "$f"
  jq -c '.[] | {type: "assistant", message: {content: [{type: "tool_use", name: (if has("command") then "Bash" else "Read" end), input: .}]}}' <<<"$1" >> "$f"
  printf '%s' "$f"
}
cmp() { # <transcript>
  printf '%s\n' "$(good_run)" > "$T/run.md"
  TRANSCRIPT=$1 bash scripts/live-run-checks.sh --compaction "$T/run.md" "$host_ok" 7 2>/dev/null
  printf 'rc=%s\n' "$?"
}
both='[{"file_path": "/s/ship/k/ship-7/run.md"}, {"file_path": "/c/.claude/skills/ship-run/reference/implement.md"}]'
check "a run that re-reads the Run file and the last flip's reference passes" "rc=0" "$(cmp "$(transcript "$both")")"
check "a run that re-reads neither is named" "compaction: the Run file was not re-read after the boundary
compaction: reference/implement.md was not re-read after the boundary
rc=1" "$(cmp "$(transcript '[]')")"
check "an earlier flip's reference is not the last one" "compaction: reference/implement.md was not re-read after the boundary
rc=1" "$(cmp "$(transcript '[{"file_path": "/s/ship-7/run.md"}, {"file_path": "/c/ship-run/reference/isolate.md"}]')")"
check "a read before the boundary does not count" "compaction: the Run file was not re-read after the boundary
rc=1" "$(t=$(transcript '[{"command": "cat .claude/skills/ship-run/reference/implement.md"}]'); sed -i '1i {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/s/ship-7/run.md"}}]}}' "$t"; cmp "$t")"
check "another skill's reference of the same name does not count" "compaction: reference/implement.md was not re-read after the boundary
rc=1" "$(cmp "$(transcript '[{"file_path": "/s/ship-7/run.md"}, {"file_path": "/c/.claude/skills/tdd/reference/implement.md"}]')")"
check "another issue's Run file does not count" "compaction: the Run file was not re-read after the boundary
rc=1" "$(cmp "$(transcript '[{"file_path": "/s/ship-17/run.md"}, {"file_path": "/c/ship-run/reference/implement.md"}]')")"
check "a Bash command that reads the records counts" "rc=0" \
  "$(cmp "$(transcript '[{"command": "sed -n 1,40p /s/ship-7/run.md"}, {"command": "sed -n \u0027/^## Phase 4/,/^## Phase 5/p\u0027 .claude/skills/ship-run/reference/implement.md | head"}]')")"
check "a Bash command that only names the records does not count" "compaction: the Run file was not re-read after the boundary
compaction: reference/implement.md was not re-read after the boundary
rc=1" "$(cmp "$(transcript '[{"command": "echo /s/ship-7/run.md .claude/skills/ship-run/reference/implement.md"}]')")"
check "a mechanic handed the Run file path does not count" "compaction: the Run file was not re-read after the boundary
rc=1" "$(cmp "$(transcript '[{"command": "run-file.sh note Evidence x --file /s/ship-7/run.md"}, {"file_path": "/c/ship-run/reference/implement.md"}]')")"
check "a Bash command that writes the records does not count" "compaction: the Run file was not re-read after the boundary
compaction: reference/implement.md was not re-read after the boundary
rc=1" "$(cmp "$(transcript '[{"command": "sed -i s/a/b/ /s/ship-7/run.md"}, {"command": "cat > .claude/skills/ship-run/reference/implement.md"}]')")"
check "a transcript with no boundary is named" "compaction: no compact boundary in the transcript
rc=1" "$(t=$(transcript "$both"); sed -i '/compact_boundary/d' "$t"; cmp "$t")"
# What the compaction re-attached counts: a `file` attachment carries the Run
# file's content into the summarised context, as a Read would (#1532's live run).
attached() { # <filename> <attachment type> [<content as JSON>]
  local t
  t=$(transcript '[{"file_path": "/c/ship-run/reference/implement.md"}]')
  sed -i "/invoked_skills/a $(jq -cn --arg f "$1" --arg k "$2" --argjson c "${3:-\"x\"}" '{type: "attachment", attachment: {type: $k, filename: $f, content: $c}}')" "$t"
  cmp "$t"
}
check "the Run file re-attached by the compaction counts as a re-read" "rc=0" "$(attached /s/ship-7/run.md file)"
check "a compact_file_reference to the Run file does not count" "compaction: the Run file was not re-read after the boundary
rc=1" "$(attached /s/ship-7/run.md compact_file_reference)"
check "the Run file re-attached with null content does not count" "compaction: the Run file was not re-read after the boundary
rc=1" "$(attached /s/ship-7/run.md file null)"
check "another issue's Run file re-attached does not count" "compaction: the Run file was not re-read after the boundary
rc=1" "$(attached /s/ship-17/run.md file)"
check "a compaction that did not re-inject ship-run is named, as a resume would leave it" "compaction: no invoked_skills attachment naming ship-run after the boundary
rc=1" "$(t=$(transcript "$both"); sed -i '/invoked_skills/d' "$t"; cmp "$t")"
check "another skill's attachment does not count" "compaction: no invoked_skills attachment naming ship-run after the boundary
rc=1" "$(t=$(transcript "$both"); sed -i 's/"ship-run"/"tdd"/' "$t"; cmp "$t")"
check "a second compaction is named" "compaction: 2 compact boundaries in the transcript, want 1
rc=1" "$(t=$(transcript "$both"); sed -i '1i {"type":"system","subtype":"compact_boundary"}' "$t"; cmp "$t")"
check_rc "a missing transcript is tooling" 2 "$(cmp "$T/nope.jsonl" | tail -n 1 | sed 's/^rc=//')"
check "the happy checks still hold under --compaction" "issue: not claimed" \
  "$(printf '%s\n' "$(good_run)" > "$T/run.md"; TRANSCRIPT=$(transcript "$both") bash scripts/live-run-checks.sh --compaction "$T/run.md" "$(host_of '[]' "$good_body")" 7 2>/dev/null)"

finish
