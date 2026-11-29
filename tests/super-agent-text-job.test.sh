#!/usr/bin/env bash
# super-agent's `text-job`, driven through its command line over fake `agy`,
# `claude` and `codex` binaries on PATH (tests/super-agent-fake.sh for agy): a
# bounded text job runs from a scratch worktree of the repo through each driver,
# under agy's session allow list, claude's --allowedTools with dontAsk or codex's
# read-only sandbox, never with all permissions skipped, and the scratch worktree
# is read-only while it runs and gone afterwards (grok: its own test file).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/tools" "$tmp/fake"
for t in bash env jq awk sed grep cat mktemp mv rm mkdir dirname basename tr head tail date timeout sort cut wc chmod diff git id; do
  ln -s "$(command -v $t)" "$tmp/tools/$t" 2>/dev/null || true
done
export PATH="$tmp/bin:$tmp/tools" SA_FAKE=$tmp/fake
sa_fake_install "$tmp/bin"
J() { bash "$s/text-job.sh" --driver agy "$@"; }

repo=$tmp/repo
git init -q "$repo" && git -C "$repo" -c user.email=a@b -c user.name=n commit -q --allow-empty -m init || exit 2
ok='{"conversation_id":"c","status":"SUCCESS","response":"the summary","duration_seconds":3.2,"num_turns":2}'
denied='{"conversation_id":"c","status":"SUCCESS","response":"","num_turns":1,"denied_actions":[{"action":"command","display_name":"RunCommand"}]}'
reset() { rm -f "$SA_FAKE/calls" "$SA_FAKE/agy-cwd"; sa_provider agy 0 "$ok"; }
call() { grep '^agy ' "$SA_FAKE/calls" | tail -1; }
rules() { call | sed -n "s/.*--settings \(.*\) --output-format.*/\1/p" | jq -c '.permissions.allow'; }

# --- the contract every script keeps -----------------------------------------------
out=$(bash "$s/text-job.sh" --help 2>"$tmp/err"); rc=$?
check "--help opens with its usage line" "usage: text-job" "$(sed -n 1p <<<"$out" | cut -d' ' -f1-2)"
check "--help names its stdout fields next" stdout: "$(sed -n 2p <<<"$out" | cut -c1-7)"
check_rc "--help exits 0" 0 "$rc"
check "--help writes nothing on stderr" "" "$(cat "$tmp/err")"
usage=$(sed -n 1p <<<"$out")
reset
refused() { # <case> <args>...: a malformed call exits 2
  local c=$1; shift
  bash "$s/text-job.sh" "$@" >/dev/null 2>&1; check_rc "$c exits 2" 2 "$?"
}
refused "an unknown flag" --driver agy --bogus
refused "no driver" --repo "$repo" --task x
refused "an unknown driver" --driver cursor --repo "$repo" --task x
refused "no repo" --driver agy --task x
refused "no task" --driver agy --repo "$repo"
refused "a missing repo" --driver agy --repo "$tmp/none" --task x
refused "a zero timeout" --driver agy --repo "$repo" --task x --timeout 0
refused "an effort off the scale" --driver codex --repo "$repo" --task x --effort extreme
refused "an instance with no fleet" --driver claude --repo "$repo" --task x --instance a
refused "a fleet with no instance" --driver claude --repo "$repo" --task x --fleet "$tmp/fleet.json"
for name in '*' 'git*' rm sudo curl bash env xargs python3 find timeout nohup ksh npm make rg sort mv truncate 'a b'; do refused "--allow '$name'" --driver agy --repo "$repo" --task x --allow "$name"; done
check "a bad call answers the usage line" "$usage" "$(bash "$s/text-job.sh" --bogus 2>/dev/null | jq -r .error)"
check "and no driver ever ran" "" "$(cat "$SA_FAKE/calls" 2>/dev/null)"

# --- a job runs from a scratch worktree with an allow list and JSON output -----------------------
reset
out=$(J --repo "$repo" --task "summarise the diff"); rc=$?
check_rc "a job that answers exits 0" 0 "$rc"
check "the answer carries agy's response and status" '{"driver":"agy","status":"SUCCESS","response":"the summary"}' "$(jq -c '{driver, status, response}' <<<"$out")"
check "it asks for JSON output and prints the task after -p" 'agy -p summarise the diff' "$(call | sed 's/ --.*//')"
check "output is JSON" "--output-format json" "$(call | grep -o -- '--output-format json')"
check "the allow list is a session-only --settings JSON" 1 "$(call | grep -c -- ' --settings {"permissions":{"allow":\[')"
check "it never skips all permissions" 0 "$(grep -c -e '--dangerously-skip-permissions' "$SA_FAKE/calls")"
check "it never allows every command" 0 "$(call | grep -c 'command(\*)')"
check "the default list leans permissive: reads, searches and text tools" 1 \
  "$(rules | jq '[.[] | select(. == "command(ls)" or . == "command(cat)" or . == "command(grep)" or . == "command(head)" or . == "command(jq)" or . == "command(diff)" or . == "command(wc)")] | length == 7' | grep -c true)"
check "every rule names one binary, no wildcard or space" 0 "$(rules | jq -r '.[]' | grep -c -E '^command\([^)]*[ *][^)]*\)$')"
check "no default rule allows a program-running or writing binary" 0 \
  "$(rules | jq -r '.[]' | grep -c -E '^command\((find|rg|sort|uniq|tree|date|awk|sed)\)$')"
check "no default rule allows a deleting, privileged or network command" 0 \
  "$(rules | jq -r '.[]' | grep -c -E '^command\((rm|sudo|su|curl|wget|ssh|scp|nc|dd|git|chmod|chown|kill)\)$')"
cwd=$(cut -d"|" -f1 "$SA_FAKE/agy-cwd"); common=$(cut -d"|" -f2 "$SA_FAKE/agy-cwd")
check "agy ran in a scratch directory, not the repo" 1 "$([ "$cwd" != "$repo" ] && [ -n "$cwd" ] && echo 1 || echo 0)"
check "that directory is a worktree of the repo" "$repo/.git" "$common"
check "the scratch worktree is gone afterwards" 0 "$([ -e "$cwd" ] && echo 1 || echo 0)"
check "and the repo lists no extra worktree" 1 "$(git -C "$repo" worktree list | wc -l | tr -d ' ')"
check "the answer names what ran" "$(jq -c . <<<"$(rules)")" "$(jq -c .allow <<<"$out" | jq -c '[.[] | "command(\(.))"]')"

# --- the job's own needs and flags ------------------------------------------------------------------
reset
J --repo "$repo" --task t --allow git --allow readlink >/dev/null
check "--allow adds a binary name to the list" 2 "$(rules | jq '[.[] | select(. == "command(git)" or . == "command(readlink)")] | length')"
reset
J --repo "$repo" --task t --model claude-sonnet-4-6 --timeout 90 >/dev/null
check "--model is passed on" 1 "$(call | grep -c -- '--model claude-sonnet-4-6')"
check "--timeout bounds agy's own print time" 1 "$(call | grep -c -- '--print-timeout 90s')"

# --- a job that did not do its work is reported, never silent --------------------------------------
reset; sa_provider agy 0 "$denied"
out=$(J --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "a denied command exits 1" 1 "$rc"
check "the answer names the denial" '[{"action":"command","display_name":"RunCommand"}]' "$(jq -c .denied <<<"$out")"
check "the scratch worktree is still removed" 1 "$(git -C "$repo" worktree list | wc -l | tr -d ' ')"
reset; sa_provider agy 3 ""; mkdir -p "$tmp/boom"; printf "#!/usr/bin/env bash\necho boom >&2\nexit 3\n" > "$tmp/boom/agy"; chmod +x "$tmp/boom/agy"
out=$(PATH="$tmp/boom:$PATH" J --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "an agy exit with no answer exits 1" 1 "$rc"
check "the answer says so" "agy exited 3 with no answer: boom" "$(jq -r .error <<<"$out")"
reset; sa_provider agy 3 ""
check "with no stderr there is no dangling colon" "agy exited 3 with no answer" "$(J --repo "$repo" --task t 2>/dev/null | jq -r .error)"
reset; sa_provider agy 0 '{"status":"ERROR","response":"","error":"interrupted"}'
out=$(J --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "a status that is not SUCCESS exits 1" 1 "$rc"
reset; sa_provider agy 3 "$ok"
out=$(J --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "an agy exit that is not 0 exits 1 even with an answer printed" 1 "$rc"
check "and the answer says so" "agy exited 3" "$(jq -r .error <<<"$out")"
reset; sa_provider agy 0 '{"status":"ERROR","response":"","error":"interrupted"}'
out=$(J --repo "$repo" --task t 2>/dev/null)
check "the answer carries agy's error" interrupted "$(jq -r .error <<<"$out")"
check "the worktree is removed after a failure" 1 "$(git -C "$repo" worktree list | wc -l | tr -d ' ')"

# --- the claude and codex drivers: the same scratch worktree, each under its own confinement -------------
# Their own fakes (the shared fake only records agy's cwd): each records its call, its cwd with the repo
# it belongs to, and the account dir it ran under, then answers from provider/<name>.out.
cat > "$tmp/bin/claude" <<'FAKE'
#!/usr/bin/env bash
printf 'claude %s\n' "$*" >> "$SA_FAKE/calls"
printf '%s|%s|%s|%s\n' "$PWD" "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" "${CLAUDE_CONFIG_DIR-<unset>}" "$([ -w "$PWD" ] && echo writable || echo readonly)" >> "$SA_FAKE/claude-run"
cat "$SA_FAKE/provider/claude.out"; exit "$(cat "$SA_FAKE/provider/claude.rc")"
FAKE
cat > "$tmp/bin/codex" <<'FAKE'
#!/usr/bin/env bash
printf 'codex %s\n' "$*" >> "$SA_FAKE/calls"
printf '%s|%s\n' "$PWD" "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" >> "$SA_FAKE/codex-run"
out=''; while [ $# -gt 0 ]; do case $1 in -o) out=$2; shift 2 ;; *) shift ;; esac; done
[ ! -f "$SA_FAKE/provider/codex.out" ] || [ -z "$out" ] || printf '%s' "$(cat "$SA_FAKE/provider/codex.out")" > "$out"
echo "codex stderr" >&2; exit "$(cat "$SA_FAKE/provider/codex.rc")"
FAKE
chmod +x "$tmp/bin/claude" "$tmp/bin/codex"
printf '{"providers":{"claude2":{"driver":"claude","env":{"CLAUDE_CONFIG_DIR":"%s/acct2"}},"codex":{}}}\n' "$tmp" > "$tmp/fleet.json"
cok='{"type":"result","is_error":false,"result":"the summary","duration_ms":3200,"permission_denials":[]}'
cdenied='{"type":"result","is_error":false,"result":"I could not run it","duration_ms":900,"permission_denials":[{"tool_name":"Bash","tool_use_id":"t","tool_input":{"command":"touch x"}},{"tool_name":"Write","tool_use_id":"u","tool_input":{"file_path":"x"}}]}'
D() { bash "$s/text-job.sh" "$@"; }
reset_claude() { rm -f "$SA_FAKE/calls" "$SA_FAKE/claude-run"; sa_provider claude 0 "$cok"; }
reset_codex() { rm -f "$SA_FAKE/calls" "$SA_FAKE/codex-run"; sa_provider codex 0 "the summary"; }
ccall() { grep '^claude ' "$SA_FAKE/calls" | tail -1; }
xcall() { grep '^codex ' "$SA_FAKE/calls" | tail -1; }
scratch_ok() { # <name> <run file>: ran in a worktree of the repo that is not the repo, then removed
  local f=$SA_FAKE/$2 cwd common
  cwd=$(cut -d"|" -f1 "$f"); common=$(cut -d"|" -f2 "$f")
  check "$1 ran in a scratch directory, not the repo" 1 "$([ "$cwd" != "$repo" ] && [ -n "$cwd" ] && echo 1 || echo 0)"
  check "$1: that directory is a worktree of the repo" "$repo/.git" "$common"
  check "$1: the scratch worktree is gone afterwards" 0 "$([ -e "$cwd" ] && echo 1 || echo 0)"
  check "$1: and the repo lists no extra worktree" 1 "$(git -C "$repo" worktree list | wc -l | tr -d ' ')"
}

reset_claude
out=$(D --driver claude --repo "$repo" --task "summarise the diff" --model claude-haiku-5-5); rc=$?
check_rc "claude: a job that answers exits 0" 0 "$rc"
check "claude: the answer carries the response, nothing denied" '{"driver":"claude","status":"SUCCESS","response":"the summary","denied":[],"duration_seconds":3.2}' \
  "$(jq -c '{driver, status, response, denied, duration_seconds}' <<<"$out")"
check "claude: it prints the task after -p and asks for JSON" 'claude -p summarise the diff --output-format json' "$(ccall | sed 's/ --allowedTools.*//')"
tools=$(ccall | sed -n 's/.* --allowedTools \([^ ]*\) .*/\1/p')
check "claude: the allow list is --allowedTools Bash(<binary>:*) per default binary" \
  'Bash(ls:*),Bash(cat:*),Bash(head:*),Bash(tail:*),Bash(wc:*),Bash(grep:*),Bash(cut:*),Bash(tr:*),Bash(diff:*),Bash(jq:*),Bash(file:*),Bash(stat:*),Bash(pwd:*),Bash(echo:*),Bash(basename:*),Bash(dirname:*)' "$tools"
check "claude: dontAsk, so an unlisted command is denied, not asked" 1 "$(ccall | grep -c -- '--permission-mode dontAsk')"
check "claude: no MCP server is loaded" 1 "$(ccall | grep -c -- '--strict-mcp-config')"
check "claude: --model is passed on" 1 "$(ccall | grep -c -- '--model claude-haiku-5-5')"
check "claude: it never skips all permissions" 0 "$(grep -c -e '--dangerously-skip-permissions' "$SA_FAKE/calls")"
check "claude: it never allows every command" 0 "$(ccall | grep -c -E 'Bash\(\*\)|--allowedTools Bash |--setting-sources')"
check "claude: the answer names what ran" "$(jq -c 'split(",") | map(sub("^Bash\\("; "") | sub(":\\*\\)$"; ""))' <<<"\"$tools\"")" "$(jq -c .allow <<<"$out")"
check "claude: the answer names the scratch path" 1 "$(jq -r .worktree <<<"$out" | grep -c '/worktree$')"
scratch_ok claude claude-run
reset_claude
D --driver claude --repo "$repo" --task t --allow git >/dev/null
check "claude: --allow adds a binary" 1 "$(ccall | grep -c 'Bash(git:\*)')"
reset_claude; sa_provider claude 0 "$cdenied"
out=$(D --driver claude --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "claude: a denied command exits 1" 1 "$rc"
check "claude: the answer names each denial, the command or else the tool" '["touch x","Write"]' "$(jq -c .denied <<<"$out")"
check "claude: the scratch worktree is still removed" 1 "$(git -C "$repo" worktree list | wc -l | tr -d ' ')"
reset_claude; sa_provider claude 0 '{"type":"result","is_error":true,"result":"rate limited","permission_denials":[]}'
out=$(D --driver claude --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "claude: an is_error answer exits 1" 1 "$rc"
check "claude: the answer carries the error" "rate limited" "$(jq -r .error <<<"$out")"
check "claude: and its status" ERROR "$(jq -r .status <<<"$out")"
reset_claude; sa_provider claude 1 ""
out=$(D --driver claude --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "claude: an exit with no answer exits 1" 1 "$rc"
check "claude: the answer says so" "claude exited 1 with no answer" "$(jq -r .error <<<"$out")"
reset_claude
D --driver claude --repo "$repo" --task t --instance claude2 --fleet "$tmp/fleet.json" >/dev/null
check "claude: --instance runs under that instance's fleet env" "$tmp/acct2" "$(cut -d"|" -f3 "$SA_FAKE/claude-run")"
reset_claude
D --driver claude --repo "$repo" --task t >/dev/null
check "claude: with no --instance the caller's environment stands" "<unset>" "$(cut -d"|" -f3 "$SA_FAKE/claude-run")"
reset_claude
D --driver claude --repo "$repo" --task t --instance nope --fleet "$tmp/fleet.json" >/dev/null 2>&1; check_rc "an instance the fleet lacks exits 2" 2 "$?"
D --driver claude --repo "$repo" --task t --instance codex --fleet "$tmp/fleet.json" >/dev/null 2>&1; check_rc "an instance of another driver exits 2" 2 "$?"
check "and the driver never ran for either" "" "$(cat "$SA_FAKE/calls" 2>/dev/null)"

reset_codex
out=$(D --driver codex --repo "$repo" --task "summarise the diff" --model gpt-6-luna --effort low); rc=$?
check_rc "codex: a job that answers exits 0" 0 "$rc"
check "codex: the answer carries the response from the -o file, nothing denied" '{"driver":"codex","status":"SUCCESS","response":"the summary","denied":[]}' \
  "$(jq -c '{driver, status, response, denied}' <<<"$out")"
wt=$(jq -r .worktree <<<"$out")
check "codex: it runs exec in the scratch worktree under the read-only sandbox, ephemeral" "codex exec -C $wt --sandbox read-only --skip-git-repo-check --ephemeral -m gpt-6-luna -c model_reasoning_effort=low -o" \
  "$(xcall | sed 's| /[^ ]*/response summarise the diff$||')"
rfile=$(xcall | sed -n 's/.* -o \([^ ]*\) summarise the diff$/\1/p')
check "codex: the -o path is absolute and normalized" 1 "$(case $rfile in /*) case $rfile in *..*|*//*) echo 0 ;; *) echo 1 ;; esac ;; *) echo 0 ;; esac)"
check "codex: the task is the last word" 1 "$(xcall | grep -c ' summarise the diff$')"
check "codex: it never bypasses the sandbox or writes" 0 "$(grep -c -E 'dangerously|workspace-write|full-access' "$SA_FAKE/calls")"
check "codex: the allow list is still reported, though its sandbox is the confinement" 1 "$(jq '.allow | length > 0' <<<"$out" | grep -c true)"
scratch_ok codex codex-run
reset_codex
D --driver codex --repo "$repo" --task t >/dev/null
check "codex: no --model and no --effort pass neither" 0 "$(xcall | grep -c -E ' -m | -c ')"
reset_codex; rm -f "$SA_FAKE/provider/codex.out"; sa_provider codex 1 ""; rm -f "$SA_FAKE/provider/codex.out"
out=$(D --driver codex --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "codex: an exit with no answer file exits 1" 1 "$rc"
check "codex: the answer says so, with its stderr" "codex exited 1 with no answer: codex stderr" "$(jq -r .error <<<"$out")"
check "codex: the worktree is removed after a failure" 1 "$(git -C "$repo" worktree list | wc -l | tr -d ' ')"
reset_codex; sa_provider codex 2 "partial"
out=$(D --driver codex --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "codex: an exit that is not 0 exits 1 even with an answer file" 1 "$rc"
check "codex: and the answer says so" "codex exited 2" "$(jq -r .error <<<"$out")"
reset_claude; sa_provider claude 0 '{"type":"result","is_error":false,"result":"x","duration_ms":"soon"}'
out=$(D --driver claude --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "an answer the normaliser cannot read exits 1, inside the contract" 1 "$rc"
check "and says so by name" 'cannot read the claude answer' "$(jq -r .error <<<"$out" | cut -d: -f1)"

reset_claude
D --driver claude --repo "$repo" --task t >/dev/null
if [ "$(id -u)" -ne 0 ]; then
  check "claude: the worktree was not writable while it ran" readonly "$(cut -d"|" -f4 "$SA_FAKE/claude-run" 2>/dev/null)"
else
  skipped "claude: the worktree was not writable while it ran"
fi

finish
