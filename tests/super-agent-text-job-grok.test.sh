#!/usr/bin/env bash
# super-agent's `text-job` with the grok driver, over a fake `grok` binary on PATH:
# a bounded text job runs from a scratch worktree of the repo under grok's
# read-only tool list, never with permissions skipped, and the worktree is
# read-only while grok runs and removed afterwards. The other drivers:
# tests/super-agent-text-job.test.sh.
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
D() { bash "$s/text-job.sh" "$@"; }
repo=$tmp/repo
git init -q "$repo" && git -C "$repo" -c user.email=a@b -c user.name=n commit -q --allow-empty -m init || exit 2
scratch_ok() { # <name> <run file>: ran in a worktree of the repo that is not the repo, then removed
  local f=$SA_FAKE/$2 cwd common
  cwd=$(cut -d"|" -f1 "$f"); common=$(cut -d"|" -f2 "$f")
  check "$1 ran in a scratch directory, not the repo" 1 "$([ "$cwd" != "$repo" ] && [ -n "$cwd" ] && echo 1 || echo 0)"
  check "$1: that directory is a worktree of the repo" "$repo/.git" "$common"
  check "$1: the scratch worktree is gone afterwards" 0 "$([ -e "$cwd" ] && echo 1 || echo 0)"
  check "$1: and the repo lists no extra worktree" 1 "$(git -C "$repo" worktree list | wc -l | tr -d ' ')"
}

# grok prints ONE pretty-printed (multi-line) JSON object. The fake records its cwd, whether that cwd was
# writable while it ran, and its call, then answers from provider/grok.out.
cat > "$tmp/bin/grok" <<'FAKE'
#!/usr/bin/env bash
printf 'grok %s\n' "$*" >> "$SA_FAKE/calls"
printf '%s|%s|%s\n' "$PWD" "$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" "$([ -w "$PWD" ] && echo writable || echo readonly)" >> "$SA_FAKE/grok-run"
cat "$SA_FAKE/provider/grok.out"; exit "$(cat "$SA_FAKE/provider/grok.rc")"
FAKE
chmod +x "$tmp/bin/grok"
gok=$(jq . <<<'{"text":"the summary","stopReason":"end_turn","sessionId":"s","usage":{}}')
reset_grok() { rm -f "$SA_FAKE/calls" "$SA_FAKE/grok-run"; sa_provider grok 0 "$gok"; }
gcall() { grep '^grok ' "$SA_FAKE/calls" | tail -1; }
reset_grok
out=$(D --driver grok --repo "$repo" --task "summarise the diff"); rc=$?
check_rc "grok: a job that answers exits 0" 0 "$rc"
check "grok: the answer carries the response from the multi-line JSON, nothing denied" '{"driver":"grok","status":"SUCCESS","response":"the summary","denied":[]}' \
  "$(jq -c '{driver, status, response, denied}' <<<"$out")"
check "grok: it prints the task after -p, asks for JSON and the read-only tools, with no model" \
  'grok -p summarise the diff --output-format json --permission-mode dontAsk --tools read_file,list_dir,grep' "$(gcall)"
check "grok: it never skips permissions" 0 "$(grep -c -E 'dangerously|bypass|--permission-mode (yolo|bypass)' "$SA_FAKE/calls")"
scratch_ok grok grok-run
if [ "$(id -u)" -ne 0 ]; then
  check "grok: the worktree was not writable while it ran" readonly "$(cut -d"|" -f3 "$SA_FAKE/grok-run")"
else
  skipped "grok: the worktree was not writable while it ran"
fi
check "grok: and is removed afterwards though it was read-only" 0 "$([ -e "$(cut -d"|" -f1 "$SA_FAKE/grok-run")" ] && echo 1 || echo 0)"
reset_grok
D --driver grok --repo "$repo" --task t --model grok-4.7 --allow git >/dev/null
check "grok: --model is passed on as -m" 1 "$(gcall | grep -c -- ' -m grok-4.7$')"
check "grok: --allow is ignored, it has no per-binary list" 0 "$(gcall | grep -c git)"
reset_grok; sa_provider grok 0 "$(jq . <<<'{"text":"cut off","stopReason":"max_tokens"}')"
out=$(D --driver grok --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "grok: a stopReason other than end_turn exits 1" 1 "$rc"
check "grok: the answer says why" "grok stopped: max_tokens" "$(jq -r .error <<<"$out")"
reset_grok; sa_provider grok 0 "$(jq . <<<'{"text":"","stopReason":"end_turn"}')"
D --driver grok --repo "$repo" --task t >/dev/null 2>&1; check_rc "grok: an empty text exits 1" 1 "$?"
reset_grok; sa_provider grok 1 ""
out=$(D --driver grok --repo "$repo" --task t 2>/dev/null); rc=$?
check_rc "grok: an exit with no answer exits 1" 1 "$rc"
check "grok: the answer says so" "grok exited 1 with no answer" "$(jq -r .error <<<"$out")"
check "grok: the scratch worktree is removed after a failure" 1 "$(git -C "$repo" worktree list | wc -l | tr -d ' ')"

finish
