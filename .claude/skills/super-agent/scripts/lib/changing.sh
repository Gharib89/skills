# The changing-call patterns the scorecard's wake count, the observe hook and the call
# guard share,
# sourced by `_lib.sh`: jq definitions, spliced in front of a program. A call these
# miss counts as changing nothing, the limit the state guard admits to as well.
# shellcheck disable=SC2034  # read by scorecard.sh and observe.sh
sa_jq_changing='
  # Every `ledger.sh` subcommand that writes.
  def ledger_verbs: ["add", "adopt", "set", "rethread", "ruling", "pin", "migrate-rulings", "wait", "unwait", "need",
    "unneed", "ack", "limit", "unlimit", "take", "tell", "drop", "reset-stalls", "self"];
  # The verb sits right after `ledger.sh` and its `--ledger <file>`, so a verb word inside the
  # `--action` text of a need does not match.
  def ledger_write($verbs): "ledger\\.sh(\\s+--ledger\\s+(\"[^\"]*\"|\\x27[^\\x27]*\\x27|(\\\\.|\\S)+))?\\s+(\($verbs | join("|")))\\b";
  # The scripts that act: the ones that launch, claim, remove, merge, clean up, take
  # in or hand over (`worktree.sh` counts only its `remove` verb). A script counts
  # when it is run (first word, after `bash`/`sh` or a pipe or `;`), not when its
  # name is only read or passed `--help`.
  def acting_scripts: ["launch", "claim", "merge", "cleanup", "intake", "handover"]
    | map("(^|[;&|(]\\s*|\\b(bash|sh|source|\\.)\\s+)(\\S*/)?" + . + "\\.sh(?!\\S)(?!\\s+(-h|--help)\\b)")
    + ["worktree\\.sh[^|;&\\n]*\\sremove"];
  # The `gh` and `git` calls that write.
  def host_writes: ["\\bgh\\s+(issue|pr)\\s+(edit|close|comment|create|reopen|merge|review|ready)",
    "\\bgh\\s+api\\b[^|;&\\n]*(-X|--method)\\s*(POST|PATCH|PUT|DELETE)", "\\bgh\\s+api\\b[^|;&\\n]*\\s-[fF]\\s",
    "\\bgit\\s+(commit|push|merge|worktree\\s+(add|remove)|branch\\s+-[dD])",
    "\\bt3\\s+thread\\s+(send|launch|interrupt)"];
  # The command text with each quoted string emptied, so a commit message or a search
  # pattern that spells out a call is no call.
  def unquoted: gsub("\"([^\"\\\\]|\\\\.)*\"|\\x27[^\\x27]*\\x27"; "\"\"");
  # `gh`, then its own flags (`-R a/b`, `--repo a/b`) before the subcommand.
  def gh($sub): "\\bgh(\\s+-\\S+(\\s+[^-\\s]\\S*)?)*\\s+" + $sub + "(\\s+-\\S+(\\s+[^-\\s]\\S*)?)*\\s+";
  # A merge (the call guard refuses it): `gh pr merge`, a `gh api` call on a pull
  # `/merge` or a `mergePullRequest` mutation (read before unquoting: the query is
  # quoted), or a run of the ship `merge.sh`.
  def is_merge: (unquoted | test(gh("pr") + "merge\\b|\\bgh\\s+api\\b[^|;&\\n]*pulls/[0-9]+/merge\\b|" + acting_scripts[2]))
    or test("\\bgh\\s+api\\s+graphql\\b.*\\bmergePullRequest\\b");
  # The ask-first calls a Bash command can make (SKILL.md, Escalation): an issue closed,
  # reopened or relabelled; a thread interrupted; a fleet setting changed.
  def ask_first_issue: unquoted | test(gh("issue") + "(close|reopen)\\b|" + gh("issue") + "edit\\b[^|;&\\n]*--(add|remove)-label\\b|\\bgh\\s+api\\b[^|;&\\n]*issues/[0-9]+/labels\\b|\\bgh\\s+api\\b[^|;&\\n]*issues/[0-9]+\\b[^|;&\\n]*\\bstate=");
  def ask_first_thread: unquoted | test("\\bt3\\s+thread\\s+interrupt\\b");
  def ask_first_fleet: unquoted | test("fleet\\.sh\\b[^|;&\\n]*\\s(pin|unpin|slots)\\s");
'
