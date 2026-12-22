# shellcheck shell=bash
# shellcheck disable=SC2034  # codex_cmd is read by setup.sh, which sources this file
# Sourced by setup.sh: codex's quota command, as setup proposes it, and the
# rewrite of the default an earlier setup wrote into $existing.
# The server exits on end of input before it answers request 2 (measured, codex
# 0.166.0), so a `sleep` holds its stdin open until the reader has the request 2
# answer and kills it: the server answers in under a second. The sleep's pid and
# the server's exit reach the reader as `pid` and `exit` lines on fd 4, beside
# the server's own output. Plain pipes, no FIFO: a command killed while it was
# still starting left the FIFO's folder behind, or hung opening it (#1677).
# The answer is found by parsing each line's id, not by its text, since JSON
# member order is free. The command keeps the server's exit and prints all it
# printed.
codex_cmd=$(cat <<'CMD'
{ { bash -c 'echo "pid $PPID"' >&4; printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"super-agent","version":"0"}}}' '{"jsonrpc":"2.0","method":"initialized"}' '{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}'; exec sleep 15 4>&-; } | { timeout 15 codex app-server 4>&-; echo "exit $?" >&4; }; } 4>&1 | { w='' rc=1; while IFS= read -r l; do case $l in 'pid '*) w=${l#pid }; continue ;; 'exit '*) rc=${l#exit }; [ -z "$w" ] || kill "$w" 2>/dev/null; continue ;; esac; printf '%s\n' "$l"; [ -n "$w" ] && jq -e '.id == 2' <<<"$l" >/dev/null 2>&1 && kill "$w" 2>/dev/null && w=''; done; exit "$rc"; }
CMD
)
# A fleet file an earlier setup wrote may hold either old default: rewritten.
codex_cmd_old="{ printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"super-agent\",\"version\":\"0\"}}}' '{\"jsonrpc\":\"2.0\",\"method\":\"initialized\"}' '{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"account/rateLimits/read\"}' ; sleep 4; } | timeout 15 codex app-server"
rewrite_default '.providers | objects | .[] | objects | .quota_command' "$codex_cmd_old" "$codex_cmd"
codex_cmd_fifo=$(cat <<'CMD'
d=$(mktemp -d) && trap 'rm -rf "$d"' EXIT && mkfifo "$d/in" && { timeout 15 codex app-server <"$d/in" | { exec 3<>"$d/in"; printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"super-agent","version":"0"}}}' '{"jsonrpc":"2.0","method":"initialized"}' '{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}' >&3; while IFS= read -r l; do printf '%s\n' "$l"; jq -e '.id == 2' <<<"$l" >/dev/null 2>&1 && break; done; exec 3>&-; cat; }; exit "${PIPESTATUS[0]}"; }
CMD
)
rewrite_default '.providers | objects | .[] | objects | .quota_command' "$codex_cmd_fifo" "$codex_cmd"
