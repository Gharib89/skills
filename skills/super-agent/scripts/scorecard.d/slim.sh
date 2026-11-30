# The transcripts as slim records, sourced by `scorecard row`: it reads the
# caller's $files and sets $slim.

# shellcheck disable=SC2154,SC2034  # files comes from scorecard.sh; slim is read there
# One slim record per transcript entry, file by file in order, so a 30 MB
# transcript is never held whole: a user entry's text (null for a tool result),
# an assistant entry's usage, texts and tool calls.
slim=$(for i in ${files[@]+"${!files[@]}"}; do
  jq -cR --argjson f "$i" 'fromjson? // empty | select(type == "object" and (.isSidechain | not))
    | if .type == "user" then (.message.content) as $c
      | {f: $f, ts: .timestamp, u: true, origin: (.origin.kind? // null),
         skip: ((.isCompactSummary // false) or (.isMeta // false)), compact: (.isCompactSummary // false),
         text: (if ($c | type) == "string" then $c
           elif ($c | type) == "array" then (if any($c[]; .type? == "tool_result") then null
             else [$c[] | select(.type? == "text") | .text] | join(" ") end)
           else null end)}
    elif .type == "assistant" and .message.model != "<synthetic>" then .message as $m
      | {f: $f, ts: .timestamp, id: $m.id,
         use: ($m.usage // {} | {in: (.input_tokens // 0), cw: (.cache_creation_input_tokens // 0),
           cr: (.cache_read_input_tokens // 0), out: (.output_tokens // 0)}),
         texts: [$m.content[]? | select(.type == "text") | .text],
         tools: [$m.content[]? | select(.type == "tool_use")
           | {name, id, cmd: (.input.command? // null), bg: (.input.run_in_background? // false),
              q: (.input.query? // null), sk: (.input.skill? // null)}]}
    else empty end' "${files[$i]}" || exit 1
done | jq -sc .) || sa_tooling "cannot read the transcripts"
