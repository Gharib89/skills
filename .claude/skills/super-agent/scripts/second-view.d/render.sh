# The merge answer's check and the comment's rendering for `second-view`, sourced by `run.sh`.
# They read the caller's $work, $label, $brief and $letters.

# shellcheck disable=SC2154  # work, label, brief and letters come from second-view.sh and run.sh

# sv_vendor <driver>: the name a comment gives a driver.
sv_vendor() { case $1 in claude) printf Claude ;; codex) printf Codex ;; grok) printf Grok ;; *) printf '%s' "$1" ;; esac; }

# sv_merge_reason <merge answer JSON> <ids JSON array>: empty when the answer holds every id
# exactly once, each `only` list holds its own letter's ids and each group holds ids from at
# least two reads; else what is wrong with it.
sv_merge_reason() {
  jq -r --argjson ids "$2" 'try (
      def groups: (.shared // []) + (.disagree // []);
      . as $m | ([groups[][]] + [(.only // {}) | to_entries[] | .value[]]) as $got
      | ($got | group_by(.) | map(select(length > 1) | .[0])) as $rep
      | ($ids - $got) as $miss | ($got - $ids) as $inv
      | if ($m | type) != "object" then "the answer has the wrong shape"
        elif ($miss | length) > 0 then "dropped \($miss | join(" "))"
        elif ($rep | length) > 0 then "repeated \($rep | join(" "))"
        elif ($inv | length) > 0 then "invented \($inv | join(" "))"
        elif any((.only // {}) | to_entries[]; .key as $L | .value | any(.[]; .[0:1] != $L)) then "an only list holds another read'"'"'s id"
        elif any(groups[]; (map(.[0:1]) | unique | length) < 2) then "a group holds one read only"
        else "" end
    ) catch "the answer has the wrong shape"' <<<"$1"
}

# sv_sections <merge answer JSON>: {points: {shared, only_A, ...}, ids: {<id>: <section>}}.
sv_sections() {
  jq -c '{points: ({shared: (.shared // [] | length)} + ((.only // {}) | with_entries({key: "only_\(.key)", value: (.value | length)})) + {disagree: (.disagree // [] | length)}),
    ids: (reduce ((((.shared // [])[][] | [., "shared"]), ((.disagree // [])[][] | [., "disagree"]), ((.only // {}) | to_entries[] | .key as $L | .value[] | [., "only_\($L)"]))) as $p ({}; .[$p[0]] = $p[1]))}' <<<"$1"
}

# sv_render <merge answer JSON or null> <one_view reason or empty>: $work/comparison.md. $work/texts.json
# maps each id to its point, $work/vendors.json each letter to its vendor and $work/raws.json to its answer.
sv_render() {
  jq -nr --arg label "$label" --arg brief "$brief" --arg why "$2" --argjson m "$1" --slurpfile t "$work/texts.json" \
    --slurpfile v "$work/vendors.json" --slurpfile r "$work/raws.json" '
    $t[0] as $t | $v[0] as $v | $r[0] as $r
    | def item: "- " + (map("**\(.)** \($t[.])") | join(" / "));
      def sec($h; $items): "### \($h)\n\n" + (if ($items | length) == 0 then "None." else ($items | map(item) | join("\n")) end) + "\n";
    "## Second view: \($label)\n\n"
    + (if $m == null then "One view only: \($why)\n\n" else "" end)
    + "Brief: \($brief). Readers: \($v | to_entries | map("\(.value) (\(.key))") | join(", ")).\n\n"
    + (if $m == null then "### Points\n\n" + ($t | keys | map([.]) | map(item) | join("\n")) + "\n"
       else sec(if ($v | length) > 2 then "Raised by more than one" else "Both raised" end; $m.shared // [])
         + ($v | keys | map(. as $L | "\n" + sec("Only \($v[$L])"; ($m.only[$L] // []) | map([.]))) | join(""))
         + "\n" + sec("They disagree"; $m.disagree // []) end)
    + "\n<details><summary>Raw reads</summary>\n\n"
    + ($r | to_entries | map("**Read \(.key) (\($v[.key]))**\n\n\(.value)\n") | join("\n"))
    + "\n</details>"' > "$work/comparison.md"
}
