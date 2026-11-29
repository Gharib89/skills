#!/usr/bin/env bash
# Fixtures shared by super-agent's second-view tests, sourced after tests/lib.sh,
# tests/super-agent-fake.sh and tests/super-agent-route-lib.sh. Needs $tmp from the sourcing
# test. The fake `claude`, `codex` and `grok` binaries answer the reader prompt from
# `<driver>.read` and the merge prompt (the one holding "Read A") from `<driver>.merge`, both in
# $SA_FAKE, and exit with `<driver>.rc` for a read (0 when absent). Each records its prompt
# (`<driver>.<n>.prompt`) and a line `<kind>|<cwd>|<writable or readonly>` in `<driver>.runs`.
# shellcheck disable=SC2154,SC2034

now=1793979000
export SA_NOW=$now
s=skills/super-agent/scripts
state=$tmp/state
led=$state/ledger.json
table=$state/second-views.jsonl
SV() { bash "$s/second-view.sh" "$@"; }

sv_install() { # the bare PATH ($SA_FAKE exported first): tools, the shared fakes, and one fake per reader driver
  mkdir -p "$tmp/bin" "$tmp/tools" "$SA_FAKE/gh" "$SA_FAKE/threads"
  local t
  for t in bash env jq awk sed grep cat mktemp mv rm mkdir dirname basename tr head tail date timeout sort cut wc chmod diff git uniq tee cp ls; do
    ln -sf "$(command -v $t)" "$tmp/tools/$t" 2>/dev/null || true
  done
  sa_fake_install "$tmp/bin"
  local d
  for d in claude codex grok; do
    cat > "$tmp/bin/$d" <<'FAKE'
#!/usr/bin/env bash
d=$(basename "$0"); task=''
if [ "$d" = codex ]; then out=''; while [ $# -gt 0 ]; do case $1 in -o) out=$2; shift 2 ;; *) task=$1; shift ;; esac; done
else while [ $# -gt 0 ]; do case $1 in -p) task=$2; shift 2 ;; *) shift ;; esac; done; fi
n=$(ls "$SA_FAKE" | grep -c "^$d\..*\.prompt$"); printf '%s' "$task" > "$SA_FAKE/$d.$((n + 1)).prompt"
case $task in *"Read A"*) kind=merge ;; *) kind=read ;; esac
printf '%s|%s|%s\n' "$kind" "$PWD" "$([ -w "$PWD" ] && echo writable || echo readonly)" >> "$SA_FAKE/$d.runs"
text=$(cat "$SA_FAKE/$d.$kind" 2>/dev/null)
rc=0; [ "$kind" = merge ] || rc=$(cat "$SA_FAKE/$d.rc" 2>/dev/null || echo 0)
[ "$rc" -eq 0 ] || exit "$rc"
case $d in
  claude) jq -cn --arg t "$text" '{type: "result", is_error: false, result: $t, duration_ms: 10, permission_denials: []}' ;;
  codex) printf '%s' "$text" > "$out" ;;
  grok) jq -n --arg t "$text" '{text: $t, stopReason: "end_turn", sessionId: "s"}' ;;
esac
FAKE
    chmod +x "$tmp/bin/$d"
  done
  export PATH="$tmp/bin:$tmp/tools"
}

# sv_fleet: providers claude, codex and grok (the first two read their quota from files the test
# rewrites), and the design and text rows
sv_fleet() {
  jq -n --argjson r "$sa_routes_default" --arg c "cat $tmp/claude-quota.out" --arg x "cat $tmp/codex-quota.out" \
    '{routes: ($r + {text: [{driver: "codex", model: "gpt-6-luna", effort: "low"}]}),
      providers: {claude: {driver: "claude", quota_command: $c}, codex: {driver: "codex", quota_command: $x}, grok: {driver: "grok"}}}' > "$tmp/fleet.json"
  # the read after the run: claude 60% left in its week, codex 70%
  printf '%s\n' '{"result":"Current week (all models): 40% used · resets Dec 5, 12pm (UTC)"}' > "$tmp/claude-quota.out"
  printf '%s\n' '{"id":2,"result":{"rateLimits":{"secondary":{"windowDurationMins":10080,"usedPercent":30,"resetsAt":1794500000}}}}' > "$tmp/codex-quota.out"
}
# sv_quota <claude remaining> <codex remaining> [<codex five-hour remaining>]: the read before the run
# (a week 0.5 weeks from its reset, so 0.5 is the pace line)
sv_quota() {
  local b x; b=$(wk week "$2" 0.5)
  if [ -n "${3:-}" ]; then x=$(bk "$b" "$(jq -cn --argjson r "$3" '{id: "session", window: "5h", remaining: $r, resets: "x"}')"); else x=$(bk "$b"); fi
  quotas "$(inst claude claude "$1" ok "$(bk "$(wk week "$1" 0.5)")")" "$(inst codex codex "$2" ok "$x")" "$(inst grok grok null ok)"
}
sv_reset() { # a fresh state, fakes, fleet and quota
  rm -rf "$state" "$SA_FAKE"; mkdir -p "$state" "$SA_FAKE/gh" "$SA_FAKE/threads"
  sv_fleet; sv_quota 0.9 0.9
  printf '1. Claude point one (a.md)\n2. Claude point two (a.md)\n3. Claude point three (a.md)\n' > "$SA_FAKE/claude.read"
  printf '1. Codex point one (b.md)\n2. Codex point two (b.md)\n' > "$SA_FAKE/codex.read"
  printf '1. Grok point one (c.md)\n' > "$SA_FAKE/grok.read"
}
