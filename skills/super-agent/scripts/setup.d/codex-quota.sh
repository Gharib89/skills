# shellcheck shell=bash
# shellcheck disable=SC2034  # codex_cmd is read by setup.sh, which sources this file
# Sourced by setup.sh: codex's quota command, as setup proposes it, and the
# rewrite of the default an earlier setup wrote into $existing.
# The server exits on end of input before it answers request 2 (measured, codex
# 0.166.0), so its stdin, a FIFO, is held open until the request 2 answer has
# been read, then closed: the server answers in under a second (0.9 s, codex
# 0.173.0), where the fixed `sleep 4` this replaced always took 4 s. The answer
# is found by parsing each line's id, not by its text, since JSON member order
# is free. The command keeps the server's exit and prints all it printed.
codex_cmd=$(cat <<'CMD'
d=$(mktemp -d) && trap 'rm -rf "$d"' EXIT && mkfifo "$d/in" && { timeout 15 codex app-server <"$d/in" | { exec 3<>"$d/in"; printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"super-agent","version":"0"}}}' '{"jsonrpc":"2.0","method":"initialized"}' '{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}' >&3; while IFS= read -r l; do printf '%s\n' "$l"; jq -e '.id == 2' <<<"$l" >/dev/null 2>&1 && break; done; exec 3>&-; cat; }; exit "${PIPESTATUS[0]}"; }
CMD
)
# A fleet file an earlier setup wrote holds the old default, which the merge
# would keep as the owner's value, so it is rewritten to the new one.
codex_cmd_old="{ printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"super-agent\",\"version\":\"0\"}}}' '{\"jsonrpc\":\"2.0\",\"method\":\"initialized\"}' '{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"account/rateLimits/read\"}' ; sleep 4; } | timeout 15 codex app-server"
existing=$(jq -c --arg o "$codex_cmd_old" --arg n "$codex_cmd" \
  'if (.providers | type) == "object" then .providers |= map_values(if type == "object" and .quota_command == $o then .quota_command = $n else . end) else . end' <<<"$existing")
