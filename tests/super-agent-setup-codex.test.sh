#!/usr/bin/env bash
# super-agent's `setup` proposes a codex quota command that closes the app
# server's stdin as soon as request 2 is answered, rather than after a fixed
# sleep: it prints what the old command printed, in a fraction of its time, and
# a fleet file still holding the old default command gets the new one.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/super-agent-setup-lib.sh
sa_machine laptop 12 32768 ""
sa_provider claude 0 "$claude_ok"; sa_provider agy 0 "$agy_ok"
sa_environments '[]'; sa_github alice

# A codex that serves JSON-RPC the way the real one does: it answers each
# request as it reads it, and exits at end of input, without the request 2 answer
# when the input ends while it is still working on it (measured, codex 0.166.0).
mkdir -p "$tmp/rpc"
cat > "$tmp/rpc/codex" <<'FAKE'
#!/usr/bin/env bash
[ "$*" = app-server ] || exit 9
while IFS= read -r l; do
  case $l in
    *'"id":1,'*) echo '{"id":1,"result":{"codexHome":"/x"}}' ;;
    *'"id":2,'*) read -r -t 0.2; [ $? -gt 128 ] || exit 0  # a timeout: the input is still open
                 echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":7}}}}'
                 echo '{"method":"account/updated","params":{}}' ;;
  esac
done
FAKE
chmod +x "$tmp/rpc/codex"
PATH=$tmp/rpc:$PATH

# The command setup proposed before this change: the requests, then a sleep
# holding stdin open while the server answers.
old_cmd="{ printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"clientInfo\":{\"name\":\"super-agent\",\"version\":\"0\"}}}' '{\"jsonrpc\":\"2.0\",\"method\":\"initialized\"}' '{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"account/rateLimits/read\"}' ; sleep 4; } | timeout 15 codex app-server"

out=$(P --name laptop); rc=$?
check_rc "a proposal exits 0" 0 "$rc"
new_cmd=$(jq -r .fleet.providers.codex.quota_command <<<"$out")
check "codex is available through the proposed command" available "$(jq -r .fleet.providers.codex.status <<<"$out")"

# ms <command> <out file>: run it the way setup does, print its exit and wall time in ms
mkdir -p "$tmp/t"
ms() { local s rc; s=$(date +%s%N); TMPDIR=$tmp/t bash -c "$1" >"$2" 2>/dev/null </dev/null; rc=$?; echo "$rc $(( ($(date +%s%N) - s) / 1000000 ))"; }  # clock-exception: the wall time is what these cases bound (date, not EPOCHREALTIME, for Bash 4.3)
read -r old_rc old_ms < <(ms "$old_cmd" "$tmp/old.out")
read -r new_rc new_ms < <(ms "$new_cmd" "$tmp/new.out")
check_rc "the old command exits 0" 0 "$old_rc"
check_rc "the new command exits 0" 0 "$new_rc"
check "the new command prints what the old one printed" "$(cat "$tmp/old.out")" "$(cat "$tmp/new.out")"
check "and its output holds the request 2 answer" 1 "$(grep -c '^{"id":2,' "$tmp/new.out")"
check "the old command waited out its sleep" 1 "$([ "$old_ms" -ge 4000 ] && echo 1 || echo "0 ($old_ms ms)")"
check "the new command stops once request 2 is answered" 1 "$([ "$new_ms" -lt 2000 ] && echo 1 || echo "0 ($new_ms ms)")"
check "it leaves no temporary folder behind" "" "$(find "$tmp/t" -mindepth 1)"

# The answer is found by its id, whatever order the server writes its members in.
sed -i 's/echo .{"id":2,"result"/echo '\''{"jsonrpc":"2.0","id":2,"result"/' "$tmp/rpc/codex"
read -r ord_rc ord_ms < <(ms "$new_cmd" "$tmp/ord.out")
check_rc "a server that writes jsonrpc before id: the command exits 0" 0 "$ord_rc"
check "and stops once request 2 is answered" 1 "$([ "$ord_ms" -lt 2000 ] && echo 1 || echo "0 ($ord_ms ms)")"
check "and prints the request 2 answer" 1 "$(grep -c '"id":2,"result"' "$tmp/ord.out")"

# A codex that fails before answering keeps its exit, as the old command did.
printf '#!/usr/bin/env bash\nexit 3\n' > "$tmp/rpc/codex"
read -r fail_rc _ < <(ms "$new_cmd" "$tmp/fail.out")
check_rc "a codex that exits 3 makes the command exit 3" 3 "$fail_rc"

# A command killed while codex is still silent removes its FIFO folder too.
printf '#!/usr/bin/env bash\nexec sleep 1\n' > "$tmp/rpc/codex"
TMPDIR=$tmp/t timeout 0.5 bash -c "$new_cmd" >/dev/null 2>&1 </dev/null; rc=$?
check_rc "the command was killed while codex was silent" 124 "$rc"
check "a killed command leaves no temporary folder behind" "" "$(find "$tmp/t" -mindepth 1)"

# Killed while it is still starting, it leaves nothing either (#1677). A mktemp
# that lingers after making its folder holds a command that uses one there.
printf '#!/usr/bin/env bash\n%q "$@"\nexec sleep 1\n' "$(command -v mktemp)" > "$tmp/rpc/mktemp"
chmod +x "$tmp/rpc/mktemp"
TMPDIR=$tmp/t timeout 0.5 bash -c "$new_cmd" >/dev/null 2>&1 </dev/null; rc=$?
rm "$tmp/rpc/mktemp"
check_rc "the command was killed while it was starting" 124 "$rc"
check "a command killed while starting leaves no temporary folder behind" "" "$(find "$tmp/t" -mindepth 1)"

# A fleet file a previous setup wrote holds the old default; a re-run rewrites it.
mkdir -p "$(dirname "$fleet")"
jq --arg c "$old_cmd" '.providers.codex.quota_command = $c' <<<"$(jq .fleet <<<"$out")" > "$fleet"
out=$(P --name laptop)
check "a file holding the old default codex command gets the new one" "$new_cmd" "$(jq -r .fleet.providers.codex.quota_command <<<"$out")"
fifo_cmd=$(cat <<'CMD'
d=$(mktemp -d) && trap 'rm -rf "$d"' EXIT && mkfifo "$d/in" && { timeout 15 codex app-server <"$d/in" | { exec 3<>"$d/in"; printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"super-agent","version":"0"}}}' '{"jsonrpc":"2.0","method":"initialized"}' '{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}' >&3; while IFS= read -r l; do printf '%s\n' "$l"; jq -e '.id == 2' <<<"$l" >/dev/null 2>&1 && break; done; exec 3>&-; cat; }; exit "${PIPESTATUS[0]}"; }
CMD
)
jq --arg c "$fifo_cmd" '.providers.codex.quota_command = $c' <<<"$(jq .fleet <<<"$out")" > "$fleet"
check "a file holding the FIFO default codex command gets the new one" "$new_cmd" "$(P --name laptop | jq -r .fleet.providers.codex.quota_command)"
jq '.providers.codex.quota_command = "codex-mine"' <<<"$(jq .fleet <<<"$out")" > "$fleet"
check "an owner-edited codex command is left alone" codex-mine "$(P --name laptop | jq -r .fleet.providers.codex.quota_command)"

finish
