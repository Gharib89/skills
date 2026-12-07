# What the owner was away for, sourced by `status` after `_lib.sh`: the away line a held
# posture prints in place of the block, and the return digest that opens the first
# digest after the owner is back. Both count from the ledger alone, since the epoch
# the posture began (`lib/posture.sh`, sourced here for its jq definitions).

source "$(dirname "${BASH_SOURCE[0]}")/posture.sh" || sa_tooling "cannot source lib/posture.sh"

# Markdown links to a ticket, shared by every status row and the Since section.
# shellcheck disable=SC2034  # read by status.sh
sa_jq_links='
  def short: sub("^[^/]*/"; "");
  def link($repo; $n): "[\($repo | short)#\($n)](https://github.com/\($repo)/issues/\($n))";
  def keylink: if startswith("task:") then . else link(sub("#.*$"; ""); sub("^.*#"; "")) end;
'

# On a ledger: `away_since($since)` is {needs, merged, launched, failed, launched_items,
# failed_items}, the running totals since the epoch `$since`; a count is read from the
# ledger's own stamps (merge time, launch time, the rest a stall cap began at, the
# settle of a PR closed unmerged). `away_line` and `return_digest` print from it.
sa_jq_away="$sa_jq_posture$sa_jq_links"'
  def a_ts: if type == "string" then sub("[.][0-9]+Z$"; "Z") | fromdateiso8601 else null end;
  def away_since($since):
    [(.entries // {})[]] as $es
    | [$es[] | select((.launched_at | a_ts // 0) >= $since)] as $l
    | [$es[] | select(((.stalls // 0) >= 3 and (.rest_since | a_ts // 0) >= $since)
        or (.stage == "closed" and .observed.pr.state == "closed" and (.settled_at | a_ts // 0) >= $since))] as $f
    | {needs: ((.needs // []) | length),
       merged: ([$es[] | select((.kind // "ship") == "ship" and (.observed.pr.merged_at | a_ts // 0) >= $since)] | length),
       launched: ($l | length), failed: ($f | length),
       launched_items: [$l[].key | keylink],
       failed_items: [$f[] | (.key | keylink) + (if .observed.pr.state == "closed" and .stage == "closed" then " PR closed unmerged" else " stalled \(.stalls) times" end)]};
  def counts_text:
    [(.needs | select(. > 0) | "\(.) \(if . == 1 then "needs" else "need" end) you"),
     (.merged | select(. > 0) | "\(.) merged"), (.launched | select(. > 0) | "\(.) launched"),
     (.failed | select(. > 0) | "\(.) failed")] | join(", ");
  def away_line($p): away_since($p.since) | counts_text as $c
    | "\(if $p.kind == "off-hours" then "Off hours" else "Away" end) since \($p.since | p_clock)" + (if $c == "" then "" else ": \($c)" end);
  def duration($s): ($s / 60 | floor) as $m | ($m / 60 | floor) as $h | ($m % 60) as $r
    | if $h == 0 then "\($r) min" elif $r == 0 then "\($h) h" else "\($h) h \($r) min" end;
  # {head, since}: the digest headline and its Since section ("" when all three rows are
  # empty); `$rows` is the ledger rows now, whose Merged row opens the section
  def return_digest($last; $rows): away_since($last.since) as $d | ($d | counts_text) as $c
    | {head: "**Back after \(duration($last.ended - $last.since))\(if $c == "" then "" else ": \($c)" end).**",
       since: ([$rows.Merged // empty,
           (if $d.launched > 0 then "Launched (\($d.launched)): \($d.launched_items | join(", "))" else empty end),
           (if $d.failed > 0 then "Failed (\($d.failed)): \($d.failed_items | join(", "))" else empty end)]
         | if length == 0 then "" else (["Since \($last.since | p_clock)"] + .) | join("\n") end)};
'

# sa_away_line <posture> <ledger json>: the away line as a JSON string.
sa_away_line() { jq -c --argjson p "$1" "$sa_jq_away"'away_line($p)' <<<"$2"; }

# sa_return_digest <posture> <ledger json> <rows>: {head, since} when the owner is
# present and the stretch they were away or off for has not been digested yet (it ended
# after the ledger's `status.digest_at`), else null. A ledger with no `digest_at` has printed
# no digest, so it has no stretch to come back from: its first digest is the plain one.
sa_return_digest() {
  jq -c --argjson p "$1" --argjson rows "$3" "$sa_jq_away"'
    ($p.last // null) as $l
    | if $p.kind == "present" and $l != null and .status.digest_at != null and $l.ended > .status.digest_at then return_digest($l; $rows) else null end' <<<"$2"
}
