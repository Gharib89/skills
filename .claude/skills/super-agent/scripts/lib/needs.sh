# A need's class, its needs-you message and its working age, sourced by `_lib.sh`:
# jq definitions spliced in front of a program after `sa_jq_norm`, so `ledger need`
# and `status` share one table and one printer.
# shellcheck disable=SC2034  # read by ledger.d/needs.sh and status.sh
sa_jq_needs='
  # The class of a reason word, null for a word not in the table. A blocking need is
  # one whose thread or queue is stopped until the owner acts; an offer is one
  # nothing waits on. `ledger need` and `ledger ack` refuse a word the table lacks.
  def need_classes: {
    "permission-hold": "blocking", "merge-gate": "blocking", "scope": "blocking", "stall-cap": "blocking",
    "fault": "blocking", "no-instance": "blocking", "no-owner-skill": "blocking", "no-project": "blocking",
    "stale-ship": "blocking", "route-ask": "blocking", "owner-steered": "blocking", "triage": "blocking",
    "launch": "blocking",
    "needs-owner": "blocking",
    "daily-offer": "offer", "unqueued": "offer", "parents-done": "offer", "stale-skill": "offer",
    "pr-closed": "offer", "issue-closed": "offer", "ask-first": "offer", "owner-run": "offer",
    "verify": "offer", "cleanup": "offer", "scorecard": "offer"};
  def need_class: need_classes[.];
  # When the owner was first told of a need: its alert mark, or for a need 0.46.0
  # pushed (`pushed: true`, no `alerted`) its `since`.
  def need_alerted: .alerted // (if .pushed == true then .since else null end);
  # A need recorded before classes (no `class`) reads as blocking, so it is never quieter.
  def need_blocking: (.class // (.reason // "" | need_class) // "blocking") == "blocking";
  # The ticket the action of a need names: its second word.
  def need_ticket: .action | sub("[?]$"; "") | split(" ")[1] // "";
  # The action with its ticket (its second word) as a link: `owner/name#n` links as
  # written; `name#n` links to the key repo when the names match; anything else stays text.
  def need_action: .key as $k | need_ticket as $t | (.action | sub("[?]$"; "") | split(" ")) as $w
    | (if ($t | test("^[^/#\\s]+/[^/#\\s]+#[0-9]+$")) then $t | sub("#"; "/issues/")
       elif ($t | test("^[^/#\\s]+#[0-9]+$")) and ($k | test("^[^/#]+/[^/#]+#[0-9]+$"))
         and ($t | sub("#.*"; "") | norm_repo) == ($k | sub("#.*"; "") | sub("^[^/]*/"; "") | norm_repo)
       then ($k | sub("#.*"; "")) + "/issues/" + ($t | sub("^.*#"; ""))
       else null end) as $path
    | if $path == null then $w | join(" ")
      else [$w[0], "[\($t)](https://github.com/\($path))"] + $w[2:] | join(" ") end;
  # One need as the needs-you message prints it: the question (bold when blocking,
  # behind `Offer:` when not), a `Why:` line, then its options from 1, the first
  # recommended, or `Answer in [its thread](…).` A need recorded before these fields
  # prints its key as a link, then its action, which need not name its ticket.
  def need_keylink: .key as $k | if ($k | test("^[^/#\\s]+/[^/#\\s]+#[0-9]+$"))
    then "[\($k | sub("^[^/]*/"; ""))](https://github.com/\($k | sub("#"; "/issues/")))" else $k end;
  def need_text: (if .why == null then need_keylink + " " + (.action | sub("[?]$"; "")) else need_action end + "?") as $q
    | [if need_blocking then "**\($q)**" else "Offer: \($q)" end]
    + (if .why == null then [] else ["Why: " + (.why | if test("[.!?]$") then . else . + "." end)] end)
    + (if .answer_in != null then ["Answer in [its thread](\(.answer_in))."]
       else [(.options // []) | to_entries[] | "\(.key + 1). \(.value.label)"
         + (if .key == 0 then " (recommended)" else "" end)
         + (if .value.consequence then ": \(.value.consequence)" else "" end)] end)
    | join("\n");
  # Every open need in full, blocking first, each set apart by a blank line.
  def needs_text: [(map(select(need_blocking)) + map(select(need_blocking | not)))[] | need_text] | join("\n\n");
  # On a need (or a cleared one), the current id of its need thread moved into `closing` for the
  # reason $why, which the cleanup row (lib/need-thread.sh) then prints until it is settled. A
  # start in flight (`starting`) is marked with $why too, so the thread it makes only closes.
  def need_thread_close($why): (if (.need_thread.starting // null) == null then . else .need_thread.starting.why = $why end)
    | if (.need_thread.id // null) == null then .
    else .need_thread.closing = ((.need_thread.closing // []) + [{id: .need_thread.id, why: $why, dropped: false}]) | .need_thread.id = null end;
  # Seconds from epoch $from to epoch $to that fall on a day of $week (weekday numbers,
  # 0 Sunday) in local time, counted a local day at a time: each span ends at the next
  # local midnight (an hour off across a daylight-saving change), so no span straddles
  # two days.
  def working_seconds($from; $to; $week):
    def day_end: (localtime as $t | . + 86400 - ($t[3] * 3600 + $t[4] * 60 + ($t[5] | floor)));
    [$from | recurse(day_end; . < $to) | select(. < $to) | . as $s
      | select($week | index($s | localtime[6])) | ([day_end, $to] | min) - $s] | add // 0;
'

# sa_work_week <fleet>: the fleet file's `work_week` as JSON (Mon to Fri when it has
# none), or a refusal naming the file. `status` and `schedules` read it.
sa_work_week() {
  jq -ec '(if .work_week == null then [1,2,3,4,5] else .work_week end)
    | select(type == "array" and length > 0 and length == (unique | length) and all(type == "number" and . >= 0 and . <= 6 and . == floor))' "$1" 2>/dev/null \
    || sa_tooling "$1: not JSON, or work_week is not a non-empty list of distinct weekday numbers 0 to 6"
}
