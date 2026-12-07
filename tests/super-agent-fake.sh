# Fake `t3`, `gh` and process tools for super-agent's tests: they answer from
# files under $SA_FAKE and record every call. Sourced, never run.
#
#   bin=$(mktemp -d); source tests/super-agent-fake.sh; sa_fake_install "$bin"
#   export PATH="$bin:$PATH" SA_FAKE=<state dir>
#   sa_thread t-1 running 1 0 /wt/one feat/one-5
#   sa_pr Gharib89/skills feat/one-5 open
#
# `t3 thread show <id> --json` answers `{thread, messages}` from
# `threads/<id>.json`, after the multi-line migration warning the real CLI
# prints on STDOUT (measured on 2026-11-06, so a script has to pick out the
# JSON line); no file is a thread the server does not know: exit 1.
# `SA_T3_RC` makes a found thread exit nonzero after its answer. `t3 thread send
# <id> <message>` exits 1 for an unknown thread, else `SA_T3_SEND_RC` or `SA_T3_RC`. `notify-send`
# records its call; `systemctl --user is-active super-agent-wake.timer` prints
# active until a `timer-inactive` file exists (then `inactive`, exit 3), and
# with a `timer-unreadable` file prints nothing and exits 1, as with no user bus. `gh api
# <endpoint>` answers from `gh/<endpoint with every character outside
# [A-Za-z0-9._-] turned into _>`; no file is a 404, exit 1 with the JSON body
# on stdout like the real CLI (measured 2026-11-06), except an endpoint ending
# `/dependencies/blocked_by?per_page=100`, whose missing file answers `[]` (no blocker); a test that
# wants a blocker writes the route with sa_route, a failing read uses sa_gh_fail. A POST to an endpoint
# ending `/comments` appends the `body=` field to that route's array, as
# `{id, body, html_url, created_at, user}` (the `now` file sets the time, the `user` route's login the author;
# a `body=@<file>` field, gh's `-F` form, posts the file's text), and
# a DELETE removes its id from every comments route; any other POST answers `{}`
# or its route file. `pgrep` and `ps` record
# themselves in `proc-calls` and print nothing: a script that matches a
# process by name shows up there. Every t3 and gh call is a line of `calls`.
#
# For `setup`'s probes: `t3 environment list --json` prints the migration
# warning then `environments.json` (no file: exit 1); `gh auth status --json
# hosts` answers `gh-auth.json`, the real shape (measured 2026-11-06); `nproc`,
# `free -m`, `uptime`, `nvidia-smi` and `hostname` answer from `probe/` (sa_machine
# sets them; no GPU line is no tool, sa_gpu_failing a tool that fails; sa_load
# sets the load and the available memory, 0.50 and 21004 MB until then); `claude`, `codex` and `agy` answer from
# `provider/<name>.out` and `.rc` (sa_provider; no .rc is exit 0), or for the account
# whose CLAUDE_CONFIG_DIR basename matches from `provider/<name>@<dir>.*` (sa_account;
# `claude auth status` from sa_claude_auth; sa_instances writes the saved
# `orchestrator_capabilities` list; sa_worktree_repo a real throwaway repo), and a
# provider named in SA_FAKE_ABSENT at install time is not installed; `agy` also
# records the directory it was run in and that directory's git common dir, a line of
# `agy-cwd`. `sleep` runs
# the one-shot script `on-sleep` first, to change what the fakes answer while a
# script waits. `ssh` answers per target from `ssh/<target>.*` (sa_ssh), or runs the command
# on a machine (`machines/<target>/`, tests/super-agent-on-machine-lib.sh) when it has no fixed answer.

# No test reaches the thread it runs in: the wake command's watcher sends its wake
# line to $T3CODE_THREAD_ID when the ledger names no own thread, and a watcher that
# outlives its test's PATH would call the real `t3`.
unset T3CODE_THREAD_ID
# sa_stop_watcher <ledger>: stop the watcher a wake command left running on that ledger.
# The wake command starts it with setsid: its whole session goes, the --wake wrapper
# included, unless that session is the test's own.
sa_stop_watcher() {
  local p sid
  p=$(cat "$1.watch" 2>/dev/null) || return 0
  [ -n "$p" ] || return 0
  sid=$(/bin/ps -o sid= -p "$p" 2>/dev/null | tr -d " ")
  if [ -n "$sid" ] && [ "$sid" != 0 ] && [ "$sid" != "$(/bin/ps -o sid= -p $$ | tr -d " ")" ]; then pkill -s "$sid" 2>/dev/null; else pkill -P "$p" 2>/dev/null; kill "$p" 2>/dev/null; fi
}

sa_fake_install() { # <dir>
  printf '%s\n' "$(< "${BASH_SOURCE[0]%/*}/super-agent-fake-t3.sh")" > "$1/t3"
  cat > "$1/gh" <<'FAKE'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$SA_FAKE/calls"
if [ "$1 $2" = "auth status" ]; then
  [ -f "$SA_FAKE/gh-auth.json" ] || { echo "gh: not logged in" >&2; exit 1; }
  cat "$SA_FAKE/gh-auth.json"; exit 0
fi
[ "$1" = api ] || { echo "fake gh: unsupported: $*" >&2; exit 2; }
shift; method=GET ep='' body=''
while [ $# -gt 0 ]; do
  case $1 in
    -X|--method) method=$2; shift 2 ;;
    -f|-F|--field|--raw-field) case $2 in body=*) body=${2#body=} ;; esac; shift 2 ;;
    -*) shift ;;
    *) [ -n "$ep" ] || ep=$1; shift ;;
  esac
done
# `gh-fail` (sa_gh_fail) holds `<substring> <n>`: the next n calls whose endpoint
# holds the substring fail with a 502, then answer as normal.
if [ -f "$SA_FAKE/gh-fail" ]; then
  read -r pat n < "$SA_FAKE/gh-fail"
  case $ep in *"$pat"*) if [ "${n:-0}" -gt 0 ]; then
    echo "$pat $((n - 1))" > "$SA_FAKE/gh-fail"
    printf '%s' '{"message":"Bad Gateway","status":"502"}'; echo "gh: Bad Gateway (HTTP 502)" >&2; exit 1
  fi ;; esac
fi
route() { printf '%s' "$1" | sed 's/[^A-Za-z0-9._-]/_/g'; }
f="$SA_FAKE/gh/$(route "$ep")"
case $method in
  POST)
    case $ep in
      */comments)
        # A new comment joins the issue's list, after the one-shot `on-post` script ran (a rival's claim landing first).
        if [ -f "$SA_FAKE/on-post" ]; then bash "$SA_FAKE/on-post"; rm -f "$SA_FAKE/on-post"; fi
        [ -f "$f" ] || echo '[]' > "$f"
        case $body in @*) body=$(cat "${body#@}") ;; esac
        c=$(jq -c --arg b "$body" --arg h "https://github.com/${ep#repos/}" --arg t "$(cat "$SA_FAKE/now" 2>/dev/null || echo 2026-11-06T12:00:00Z)" \
          --arg u "$(jq -r '.login // "octo"' "$SA_FAKE/gh/user" 2>/dev/null)" \
          '(([.[].id] | max // 1000) + 1) as $i | {id: $i, body: $b, html_url: "\($h | sub("/comments$"; ""))#issuecomment-\($i)", created_at: $t, user: {login: $u}}' "$f")
        jq -c --argjson c "$c" '. + [$c]' "$f" > "$f.new" && mv "$f.new" "$f"
        printf '%s\n' "$c" ;;
      *) if [ -f "$f" ]; then cat "$f"; else echo '{}'; fi ;;
    esac ;;
  DELETE)
    id=${ep##*/}
    for g in "$SA_FAKE"/gh/*_comments*; do
      [ -f "$g" ] || continue
      jq -c --argjson i "$id" 'map(select(.id != $i))' "$g" > "$g.new" && mv "$g.new" "$g"
    done
    echo '{}' ;;
  *)
    case $ep in */dependencies/blocked_by\?per_page=100) [ -f "$f" ] || { echo '[]'; exit 0; } ;; esac
    [ -f "$f" ] || { printf '%s' '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    cat "$f" ;;
esac
FAKE
  cat > "$1/sleep" <<'FAKE'
#!/usr/bin/env bash
if [ -f "$SA_FAKE/on-sleep" ]; then bash "$SA_FAKE/on-sleep"; rm -f "$SA_FAKE/on-sleep"; fi
exec /usr/bin/sleep "$@"
FAKE
  for p in pgrep ps; do
    printf '#!/usr/bin/env bash\nprintf "%s %%s\\n" "$*" >> "$SA_FAKE/proc-calls"\n' "$p" > "$1/$p"
  done
  cat > "$1/nproc" <<'FAKE'
#!/usr/bin/env bash
cat "$SA_FAKE/probe/cores"
FAKE
  cat > "$1/free" <<'FAKE'
#!/usr/bin/env bash
printf '              total        used        free      shared  buff/cache   available\nMem:       %s       10410        5292        2471       18557       %s\nSwap:        8191           0        8191\n' "$(cat "$SA_FAKE/probe/ram_mb")" "$(cat "$SA_FAKE/probe/avail_mb" 2>/dev/null || echo 21004)"
FAKE
  SA_BIN=$1
  cat > "$1/uptime" <<'FAKE'
#!/usr/bin/env bash
l=$(cat "$SA_FAKE/probe/load" 2>/dev/null || echo 0.50)
printf ' 14:02:11 up 3 days,  2:11,  1 user,  load average: %s, 0.58, 0.59\n' "$l"
FAKE
  cat > "$1/hostname" <<'FAKE'
#!/usr/bin/env bash
cat "$SA_FAKE/probe/hostname"
FAKE
  for p in claude codex agy grok agent; do
    case " ${SA_FAKE_ABSENT:-} " in *" $p "*) continue ;; esac
    cat > "$1/$p" <<'FAKE'
#!/usr/bin/env bash
n=$(basename "$0")
printf '%s %s\n' "$n" "$*" >> "$SA_FAKE/calls"
printf '%s|%s\n' "$n" "${CLAUDE_CONFIG_DIR-<unset>}" >> "$SA_FAKE/config-dirs"
[ "$n" != agy ] || printf '%s|%s\n' "$PWD" "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" >> "$SA_FAKE/agy-cwd"
# One account per CLAUDE_CONFIG_DIR: `provider/<name>@<dir basename>.*` answers that
# account's reads, and `claude auth status` answers `claude-auth@<dir basename>.rc`
# (no file: signed in), the way the real CLI exits 1 for a login that is gone.
k=$n d=${CLAUDE_CONFIG_DIR:+$(basename "$CLAUDE_CONFIG_DIR")}
if [ "$n" = claude ] && [ "${1:-} ${2:-}" = "auth status" ]; then
  rc=$(cat "$SA_FAKE/provider/claude-auth@$d.rc" 2>/dev/null || echo 0)
  [ "$rc" = 0 ] && echo '{"loggedIn": true}' || echo '{"loggedIn": false}'
  exit "$rc"
fi
[ "$n" != claude ] || [ "${1:-} ${2:-}" != "mcp list" ] || { cat "$SA_FAKE/provider/claude-mcp.out" 2>/dev/null || printf 't3-code: t3 mcp - \342\234\224 Connected\n'; exit "$(cat "$SA_FAKE/provider/claude-mcp.rc" 2>/dev/null || echo 0)"; }
[ -z "$d" ] || [ ! -f "$SA_FAKE/provider/$n@$d.out" ] || k=$n@$d
cat "$SA_FAKE/provider/$k.out" 2>/dev/null
exit "$(cat "$SA_FAKE/provider/$k.rc" 2>/dev/null || echo 0)"
FAKE
    chmod +x "$1/$p"
  done
  cat > "$1/notify-send" <<'FAKE'
#!/usr/bin/env bash
printf 'notify-send %s\n' "$*" >> "$SA_FAKE/calls"
FAKE
  cat > "$1/systemctl" <<'FAKE'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$SA_FAKE/calls"
[ "$*" = "--user is-active super-agent-wake.timer" ] || exit 1
[ ! -f "$SA_FAKE/timer-unreadable" ] || { echo 'Failed to connect to bus' >&2; exit 1; }
[ ! -f "$SA_FAKE/timer-inactive" ] || { echo inactive; exit 3; }
echo active
FAKE
  cat > "$1/ssh" <<'FAKE'
#!/usr/bin/env bash
printf 'ssh %s\n' "$*" >> "$SA_FAKE/calls"
while [ $# -gt 0 ]; do case $1 in -o) shift 2 ;; -*) shift ;; *) break ;; esac; done
target=$1; shift
printf '%s\t%s\n' "$target" "$*" >> "$SA_FAKE/ssh-calls"
f=$SA_FAKE/ssh/$target
# a machine (sa_on_machine) with no fixed answer runs the command there, its fakes
# answering from machines/<target>/
m=$SA_FAKE/machines/$target
if [ -d "$m" ] && [ ! -f "$f.rc" ]; then SA_FAKE=$m PATH=$m/bin:$PATH exec bash -c "$*"; fi
[ ! -f "$f.out" ] || cat "$f.out"
[ ! -f "$f.err" ] || cat "$f.err" >&2
exit "$(cat "$f.rc" 2>/dev/null || echo 0)"
FAKE
  chmod +x "$1/notify-send" "$1/systemctl" "$1/uptime" "$1/sleep" "$1/t3" "$1/gh" "$1/pgrep" "$1/ps" "$1/nproc" "$1/free" "$1/hostname" "$1/ssh"
  mkdir -p "$SA_FAKE/threads" "$SA_FAKE/gh" "$SA_FAKE/probe" "$SA_FAKE/provider" "$SA_FAKE/ssh"
}

# sa_ssh <target> <rc> [<stdout>] [<stderr>]: what `ssh ... <target> <command>`
# answers; a target with none set exits 0 and prints nothing. Every call is a
# line of `calls`, and `ssh-calls` holds `<target>\t<remote command>` per call.
sa_ssh() {
  printf '%s\n' "$2" > "$SA_FAKE/ssh/$1.rc"
  if [ -n "${3:-}" ]; then printf '%s\n' "$3" > "$SA_FAKE/ssh/$1.out"; else rm -f "$SA_FAKE/ssh/$1.out"; fi
  if [ -n "${4:-}" ]; then printf '%s\n' "$4" > "$SA_FAKE/ssh/$1.err"; else rm -f "$SA_FAKE/ssh/$1.err"; fi
}

# sa_machine <hostname> <cores> <ram_mb> [<gpu line>]: what the machine probes
# read. No GPU line removes `nvidia-smi`, a machine without the tool.
sa_machine() {
  printf '%s\n' "$1" > "$SA_FAKE/probe/hostname"; printf '%s\n' "$2" > "$SA_FAKE/probe/cores"
  printf '%s\n' "$3" > "$SA_FAKE/probe/ram_mb"; rm -f "$SA_BIN/nvidia-smi"
  [ -z "${4:-}" ] || printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s"\n' "$4" > "$SA_BIN/nvidia-smi"
  [ -z "${4:-}" ] || chmod +x "$SA_BIN/nvidia-smi"
}

# sa_load <load1> <available_mb>: the live readings `uptime` and `free -m` answer
sa_load() { printf '%s\n' "$1" > "$SA_FAKE/probe/load"; printf '%s\n' "$2" > "$SA_FAKE/probe/avail_mb"; }

# sa_finished_triage <ledger> <repo> <number>: an earlier triage run to relaunch
sa_finished_triage() {
  bash skills/super-agent/scripts/ledger.sh --ledger "$1" add --repo "$2" --number "$3" --thread old --worktree /old --branch old --kind triage >/dev/null
  sa_stage "$1" "$2#$3" closed
}

# sa_stage <ledger> <key> <stage>: put an entry in a stage the way `reconcile` does.
# `ledger set` refuses `stage`, so a fixture writes the file.
sa_stage() { jq -c --arg k "$2" --arg s "$3" '.entries[$k].stage = $s' "$1" > "$1.new" && mv "$1.new" "$1"; }

# sa_gpu_failing: a machine whose `nvidia-smi` is there and fails, as after a driver mismatch
sa_gpu_failing() {
  printf '#!/usr/bin/env bash\necho "NVIDIA-SMI has failed" >&2\nexit 9\n' > "$SA_BIN/nvidia-smi"
  chmod +x "$SA_BIN/nvidia-smi"
}

# sa_provider <claude|codex|agy> <exit code> <stdout>: what its quota command prints
sa_provider() {
  printf '%s\n' "$3" > "$SA_FAKE/provider/$1.out"; printf '%s\n' "$2" > "$SA_FAKE/provider/$1.rc"
}

# sa_account <claude|codex|agy> <config dir name> <exit code> <stdout>: what the quota
# command prints for the account whose CLAUDE_CONFIG_DIR has that basename
sa_account() {
  printf '%s\n' "$4" > "$SA_FAKE/provider/$1@$2.out"; printf '%s\n' "$3" > "$SA_FAKE/provider/$1@$2.rc"
}

# sa_claude_auth <config dir name> <exit code>: `claude auth status` for that account
sa_claude_auth() { printf '%s\n' "$2" > "$SA_FAKE/provider/claude-auth@$1.rc"; }
# sa_mcp_list <text> [<rc>]: what `claude mcp list` prints, and its exit (with
# none set, one connected t3-code line)
sa_mcp_list() { printf '%s\n' "$1" > "$SA_FAKE/provider/claude-mcp.out"; echo "${2:-0}" > "$SA_FAKE/provider/claude-mcp.rc"; }
# sa_pinned_transcript <file> <names JSON array>: a transcript that loaded the
# super-agent skill, its first request listing those skills, each described as
# "<name> does a thing."
sa_pinned_transcript() {
  mkdir -p "$(dirname "$1")"
  { jq -cn '{type: "user", message: {role: "user", content: "Base directory for this skill: /x/.claude/skills/super-agent"}}'
    jq -cn --argjson n "$2" '{type: "attachment", attachment: {type: "skill_listing", isInitial: true, names: $n,
      content: ([$n[] | "- \(.): \(.) does a thing."] | join("\n"))}}'; } > "$1"
}

# sa_instances <file> <id>:<driverKind>[:disabled|:unauth|:home=<path>]...: the saved
# `orchestrator_capabilities` answer, in the shape measured on 2026-11-08: one row per
# instance with `providerInstanceId`, `driverKind`, `models` and `constraints`, and no
# `enabled` flag (a disabled row says so in `constraints`). A pi row lists the agy models,
# a claudeAgent row the exact Claude ids (measured 2026-11-13).
sa_instances() {
  local f=$1 spec id kind flag rows='[]'; shift
  for spec in "$@"; do
    IFS=: read -r id kind flag <<<"$spec"
    rows=$(jq -c --arg id "$id" --arg k "$kind" --arg f "${flag:-}" '. + [{providerInstanceId: $id, driverKind: $k, displayName: $id,
      models: (if $k == "pi" then [{id: "default"}, {id: "antigravity/claude-opus-4-6"}, {id: "antigravity/claude-sonnet-4-6"}, {id: "antigravity/gemini-3.8-flash"}]
               elif $k == "claudeAgent" then [{id: "claude-opus-5-5"}, {id: "claude-sonnet-5-5"}, {id: "claude-haiku-5-5"}]
               else [{id: "model-a"}] end),
      constraints: (if $f == "disabled" then ["Provider instance is disabled."]
                    elif $f == "unauth" then ["Provider is not authenticated."] else [] end)}
      + (if ($f | startswith("home=")) then {homePath: ($f | ltrimstr("home="))} else {} end)]' <<<"$rows")
  done
  jq -cn --argjson r "$rows" '{parentThreadId: "mcp:launch:x", providers: $r}' > "$f"
}

# sa_worktree_repo <dir>: a throwaway repo with a pushed `main` (`<dir>/main`, its remote
# `<dir>/origin.git`), the fake worktree's home. Needs git on the test's PATH.
sa_worktree_repo() {
  git init -q --bare -b main "$1/origin.git"
  git clone -q "$1/origin.git" "$1/main" 2>/dev/null
  git -C "$1/main" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  git -C "$1/main" push -q origin main 2>/dev/null
}

# sa_environments <json array>: what `t3 environment list --json` prints
sa_environments() { printf '%s\n' "$1" > "$SA_FAKE/environments.json"; }

# sa_github <login>...: the accounts `gh auth status --json hosts` lists, the first active
sa_github() {
  local first=true out='' l
  for l in "$@"; do
    out+=$(jq -cn --arg l "$l" --argjson a $first '{state:"success",active:$a,host:"github.com",login:$l}'),
    first=false
  done
  printf '{"hosts":{"github.com":[%s]}}\n' "${out%,}" > "$SA_FAKE/gh-auth.json"
}

# sa_thread <id> <status> <runCount> <pending> <worktree> <branch> [<last message> [<updatedAt>]]
# `updatedAt` is when the thread last changed, which for a thread at rest is when
# its run ended (measured 2026-11-12: two reads 3 s apart of a thread at rest
# answer the same stamp). A test passes a fixed one, 2099 for "inside any window"
# and 2020 for "past it", so none reads the clock.
sa_thread() {
  jq -cn --arg id "$1" --arg s "$2" --argjson n "$3" --argjson p "$4" --arg w "$5" \
    --arg b "$6" --arg m "${7:-}" --arg u "${8:-}" \
    '{thread: ({threadId: $id, status: $s, runCount: $n, pendingRequestCount: $p,
       worktreePath: $w, branch: $b, pullRequests: [], settled: false}
       + (if $u == "" then {} else {updatedAt: $u} end)),
      messages: (if $m == "" then [] else [{role: "assistant", runId: "r", text: $m}] end)}' \
    > "$SA_FAKE/threads/$1.json"
}

sa_route() { # <endpoint> <json>: what `gh api <endpoint>` answers
  printf '%s\n' "$2" > "$SA_FAKE/gh/$(printf '%s' "$1" | sed 's/[^A-Za-z0-9._-]/_/g')"
}

# sa_pr <owner/name> <branch> <open|merged|closed|none>: the PR list for a branch
sa_pr() {
  local repo=$1 branch=$2 state=$3 body
  case $state in
    open) body='[{"number":7,"state":"open","merged_at":null}]' ;;
    merged) body='[{"number":7,"state":"closed","merged_at":"2026-11-06T10:00:00Z"}]' ;;
    closed) body='[{"number":7,"state":"closed","merged_at":null}]' ;;
    none) body='[]' ;;
  esac
  sa_route "repos/$repo/pulls?head=${repo%%/*}:$(jq -rn --arg s "$branch" '$s | @uri')&state=all&sort=created&direction=desc&per_page=1" "$body"
}

# sa_pr_merged_at <owner/name> <branch> <iso time>: a merged PR that merged then
sa_pr_merged_at() {
  sa_pr "$1" "$2" merged
  local f
  f="$SA_FAKE/gh/$(printf '%s' "repos/$1/pulls?head=${1%%/*}:$(jq -rn --arg s "$2" '$s | @uri')&state=all&sort=created&direction=desc&per_page=1" | sed 's/[^A-Za-z0-9._-]/_/g')"
  jq -c --arg t "$3" 'map(.merged_at = $t)' "$f" > "$f.new" && mv "$f.new" "$f"
}

# sa_checks <owner/name> <sha> <none|pending|done>: the check runs on a head commit
sa_checks() {
  local body
  case $3 in
    none) body='{"total_count":0,"check_runs":[]}' ;;
    pending) body='{"total_count":2,"check_runs":[{"status":"completed"},{"status":"in_progress"}]}' ;;
    done) body='{"total_count":2,"check_runs":[{"status":"completed"},{"status":"completed"}]}' ;;
  esac
  sa_route "repos/$1/commits/$2/check-runs?per_page=100" "$body"
}

# sa_pr_head <owner/name> <branch> <open|merged|closed|none> <sha>: sa_pr, its PR at a head commit
sa_pr_head() {
  sa_pr "$1" "$2" "$3"
  local f
  f="$SA_FAKE/gh/$(printf '%s' "repos/$1/pulls?head=${1%%/*}:$(jq -rn --arg s "$2" '$s | @uri')&state=all&sort=created&direction=desc&per_page=1" | sed 's/[^A-Za-z0-9._-]/_/g')"
  jq -c --arg s "$4" 'map(.head = {sha: $s})' "$f" > "$f.new" && mv "$f.new" "$f"
}

sa_issue() { # <owner/name> <number> <open|closed> [<label>...]
  local r=$1 n=$2 st=$3; shift 3
  sa_route "repos/$r/issues/$n" "$(jq -cn --argjson n "$n" --arg s "$st" '{number: $n, state: $s, labels: ($ARGS.positional | map({name: .}))}' --args "$@")"
}

# sa_skill_file <owner/name> <path> <version>: the contents read of a SKILL.md on the
# repo's default branch, its frontmatter carrying that `metadata.version`
sa_skill_file() {
  sa_route "repos/$1/contents/$2" "$(jq -cn --arg v "$3" '{content: ("---\nname: x\nmetadata:\n  version: \($v)\n---\n" | @base64)}')"
}

# sa_gh_fail <endpoint substring> <n>: the next n `gh api` calls on it fail
sa_gh_fail() { printf '%s %s\n' "$1" "$2" > "$SA_FAKE/gh-fail"; }
