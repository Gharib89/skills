# The changing-call patterns the scorecard's wake count, the observe hook and the call
# guard share,
# sourced by `_lib.sh`: jq definitions, spliced in front of a program. A call these
# miss counts as changing nothing, the limit the state guard admits to as well.
# shellcheck disable=SC2034  # read by scorecard.sh, observe.sh and call-guard.sh
sa_jq_changing='
  # Every `ledger.sh` subcommand that writes.
  def ledger_verbs: ["add", "adopt", "set", "rethread", "ruling", "pin", "migrate-rulings", "wait", "unwait", "need",
    "unneed", "ack", "limit", "unlimit", "take", "tell", "drop", "reset-stalls", "self"];
  # The verb sits right after `ledger.sh` and its `--ledger <file>`, so a verb word inside the
  # `--action` text of a need does not match.
  def ledger_write($verbs): "ledger\\.sh(\\s+--ledger\\s+(\"[^\"]*\"|\\x27[^\\x27]*\\x27|(\\\\.|\\S)+))?\\s+(\($verbs | join("|")))\\b";
  # A run of the script `<name>.sh`: the first word of a command (at the start or after
  # `;`, `&`, `|`, `(` or a newline), or the word after a `bash`, `sh`, `source` or `.`
  # there, with or without a path, and not passed `--help`, so a name that is only read
  # or passed to another command (`echo bash merge.sh`) is no run.
  def run_script($n): "(?:^|[;&|(\\n])\\s*(?:(?:bash|sh|source|\\.)\\s+)?(\\S*/)?" + $n
    + "\\.sh(?!\\S)(?!\\s+(-h|--help)\\b)";
  # The scripts that act: the ones that launch, claim, remove, merge, clean up, take
  # in or hand over (`worktree.sh` counts only its `remove` verb).
  def acting_scripts: ["launch", "claim", "merge", "cleanup", "intake", "handover"] | map(run_script(.))
    + ["worktree\\.sh[^|;&\\n]*\\sremove"];
  # The `gh` and `git` calls that write.
  def host_writes: ["\\bgh\\s+(issue|pr)\\s+(edit|close|comment|create|reopen|merge|review|ready)",
    "\\bgh\\s+api\\b[^|;&\\n]*(-X|--method)\\s*(POST|PATCH|PUT|DELETE)", "\\bgh\\s+api\\b[^|;&\\n]*\\s-[fF]\\s",
    "\\bgit\\s+(commit|push|merge|worktree\\s+(add|remove)|branch\\s+-[dD])",
    "\\bt3\\s+thread\\s+(send|launch|interrupt)"];
  # The command text with each quoted string emptied, so a commit message or a search
  # pattern that spells out a call is no call.
  def unquoted: gsub("\"([^\"\\\\]|\\\\.)*\"|\\x27[^\\x27]*\\x27"; "\"\"");
  # The texts a command runs: itself unquoted, and one level in, the quoted script of a
  # `bash -c`, `sh -c`, `zsh -c` or `eval` that starts a command (at the start, after
  # `;`, `&`, `|` or `(`) and the body of a `$(...)` outside single quotes and not
  # escaped, each unquoted.
  def run_texts: [unquoted]
    + [scan("(?:^|[;&|(])\\s*(?:(?:ba|z)?sh\\s+-c|eval)\\s+(?:\"((?:[^\"\\\\]|\\\\.)*)\"|\\x27([^\\x27]*)\\x27)")
       | (.[0] // .[1]) | gsub("\\\\(?<c>.)"; .c) | unquoted]
    + [gsub("\\x27[^\\x27]*\\x27"; "") | scan("(?<!\\\\)\\$\\(([^()]*)\\)") | .[0] | unquoted];
  # The flags `gh` and its subcommands take before the next word (`-R a/b`, `--repo a/b`).
  def gh_flags: "(?:\\s+-\\S+(?:\\s+[^-\\s]\\S*)?)*";
  # `gh`, then its own flags before the subcommand and the flags of the subcommand after it.
  def gh($sub): "\\bgh" + gh_flags + "\\s+" + $sub + gh_flags + "\\s+";
  # A `gh api` write to a pull `/merge`: a PUT, or fields or input, which make gh send one.
  # A bare call is a GET, which only reads whether the pull merged.
  def merge_api: "\\bgh\\s+api\\b(?=[^|;&\\n]*pulls/[0-9]+/merge\\b)(?=[^|;&\\n]*(?:(?:-X|--method)[\\s=]*PUT\\b|\\s(?:-[fF]|--field|--raw-field|--input)[\\s=]))";
  # A merge (the call guard refuses it): `gh pr merge`, a `gh api` write to a pull
  # `/merge` or a `mergePullRequest` mutation (its query is quoted, so the mutation is
  # read in the same command segment as a `gh api graphql` the unquoted text holds), or
  # a run of the ship `merge.sh`.
  def is_merge: any(run_texts[]; test(gh("pr") + "merge\\b|" + merge_api + "|" + run_script("merge")))
    or ((unquoted | test("\\bgh\\s+api\\s+graphql\\b")) and test("\\bgh\\s+api\\s+graphql\\b[^|;&\\n]*\\bmergePullRequest\\b"));
  # The ask-first calls a Bash command can make (SKILL.md, Escalation): an issue closed,
  # reopened or relabelled; a thread interrupted; a fleet setting changed.
  def ask_first_issue: any(run_texts[]; test(gh("issue") + "(close|reopen)\\b|" + gh("issue") + "edit\\b[^|;&\\n]*--(add|remove)-label\\b|\\bgh\\s+api\\b[^|;&\\n]*issues/[0-9]+/labels\\b|\\bgh\\s+api\\b[^|;&\\n]*issues/[0-9]+\\b[^|;&\\n]*\\bstate="));
  def ask_first_thread: any(run_texts[]; test("\\bt3\\s+thread\\s+interrupt\\b"));
  def ask_first_fleet: any(run_texts[]; test("fleet\\.sh\\b[^|;&\\n]*\\s(pin|unpin|slots)\\s"));
'
