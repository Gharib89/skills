#!/usr/bin/env bash
# super-agent's `quota` honours the auth failure setup or `fleet auth-failed` recorded
# on an instance for 24 h when its source is `t3` or `launch`, on a pinned clock (SA_NOW),
# and lets the live auth command speak otherwise.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/super-agent-fake.sh
source tests/super-agent-quota-lib.sh

claude_b=$(jq -cn --arg r $'Current session: 2% used · resets x\nCurrent week (all models): 20% used · resets y' '{result:$r}')
cat > "$tmp/inst.json" <<'JSON'
{"providers": {
  "claudeAgent_b": {"driver": "claude", "env": {"CLAUDE_CONFIG_DIR": "/acct/b"}, "quota_command": "claude -p \"/usage\" --output-format json", "auth_command": "claude auth status"}}}
JSON

# the verdict setup recorded from T3 holds where no command can tell the account apart, for 24 h
reset; sa_account claude b 0 "$claude_b"
# On a pinned clock (SA_NOW, an epoch), so the window reads the same at every hour.
pin=1800000000
ts() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
now=$(ts $pin) old=$(ts $((pin - 172800)))
rec() { # <file> <source|-> <checked|-> : record failed on claudeAgent_b
  jq --arg s "$2" --arg c "$3" '.providers.claudeAgent_b.auth = "failed" | .providers.claudeAgent_b.auth_reason = "Provider is not authenticated."
    | if $s != "-" then .providers.claudeAgent_b.auth_source = $s else . end | if $c != "-" then .providers.claudeAgent_b.auth_checked = $c else . end' "$tmp/inst.json" > "$1"
}
authof() { jq -r '.providers.claudeAgent_b | "\(.auth) \(.auth_reason // "")"' <<<"$1"; }
rec "$tmp/inst2.json" t3 "$now"
check "a T3-sourced failure inside the window stands though the live command passes" 'failed Provider is not authenticated.' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" t3 "$old"
check "the same T3-sourced failure past the window no longer reads failed" 'ok ' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
# the window's edges, on a pinned clock: 86399 s old stands, exactly 86400 s old is expired
rec "$tmp/inst2.json" t3 "$(ts $((pin - 86399)))"
check "a T3-sourced failure 86399 s old stands" 'failed Provider is not authenticated.' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" t3 "$(ts $((pin - 86400)))"
check "a T3-sourced failure exactly 86400 s old is expired" 'ok ' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" t3 "$now"
check "a record that cannot be read is unknown, never a verdict" 'unknown could not read the recorded auth verdict' \
  "$(authof "$(SA_NOW=notanumber bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" command "$now"
check "a command-sourced recorded failure is cleared by a passing live command" 'ok ' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" - -
check "a legacy bare recorded failure (no source, no date) is cleared by a passing live command" 'ok ' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" t3 -
check "a T3-sourced failure with no date counts as expired" 'ok ' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" launch "$(ts $((pin - 3600)))"
check "a launch-sourced failure 1 h old stands though the live command passes" 'failed Provider is not authenticated.' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" launch "$(ts $((pin - 90000)))"
check "a launch-sourced failure 25 h old is expired" 'ok ' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" launch "$(ts $((pin - 86399)))"
check "a launch-sourced failure 86399 s old stands" 'failed Provider is not authenticated.' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
rec "$tmp/inst2.json" launch "$(ts $((pin - 86400)))"
check "a launch-sourced failure exactly 86400 s old is expired" 'ok ' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"
reset; sa_account claude b 0 "$claude_b"; sa_claude_auth b 1
rec "$tmp/inst2.json" command "$now"
check "a failing live command still reads failed over a stale record" 'failed auth command exited 1' \
  "$(authof "$(SA_NOW=$pin bash "$s/quota.sh" --fleet "$tmp/inst2.json")")"

finish
