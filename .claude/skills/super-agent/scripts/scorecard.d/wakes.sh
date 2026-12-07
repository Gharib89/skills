# What starts a wake, sourced by `scorecard row`: $sa_jq_wakes holds the jq defs
# the row reads to drop harness boilerplate from a turn start and to name what
# woke a turn.

# shellcheck disable=SC2034  # sa_jq_wakes is read by scorecard.sh
sa_jq_wakes='
def boiler: ["<local-command-", "<command-name>/compact", "<command-name>/reload-skills", "<command-name>/model",
  "This session is being continued", "Base directory for this skill", "[Image:", "<system-reminder>",
  "(Re-invocation of"] as $p | . as $t | any($p[]; . as $q | $t | startswith($q));
# What woke a turn, from its trimmed text (`Watcher:` the line a watcher the wake
# command started sends), the background commands started so
# far ($bg: tool-use id to command) and the entry origin kind ($o).
def cause($bg; $o): . as $t
  | if $t | startswith("<task-notification>") then
      (($t | capture("<tool-use-id>(?<id>.*?)</tool-use-id>").id // null) as $id | ($bg[$id // ""] // "")) as $c
      | if ($c | test("watch(-fired|-thread|-\\d+)?\\.sh")) or ($t[0:400] | test("watch"; "i")) then "watcher" else "other background" end
    elif $t | startswith("[T3 Code:") then
      if ($t[0:60] | contains("scheduled task") | not) then "other"
      elif ($t | contains("Backstop:")) or ($t | contains("Wake: reconcile")) then "backstop" else "other scheduled" end
    elif ($t | startswith("Wake: reconcile")) or ($t | startswith("Backstop:")) then "backstop"
    elif ($t | startswith("Morning report")) or ($t | startswith("Wake:")) or ($t | startswith("Quota launch wake")) then "other scheduled"
    elif $o == "plugin" or ($t | startswith("The smart-compact plugin")) then "compaction resume"
    elif $o == "peer" or ($t | startswith("Another Claude session")) then "other"
    elif ($t | startswith("Note: the T3 server restarted")) or ($t | startswith("[Your previous response"))
      or ($t | startswith("Continue where you left off")) then "restart or harness"
    elif $t | startswith("Resume the super-agent loop") then "compaction resume"
    elif $t | startswith("Wake timer:") then "wake timer"
    elif $t | startswith("Watcher:") then "watcher"
    elif $t | startswith("Recurring check:") then "recurring check"
    else "owner" end;'
