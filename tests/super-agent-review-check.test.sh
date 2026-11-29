#!/usr/bin/env bash
# super-agent's `review-check` (#1392): the four steps (floor, large, pace, refused)
# over a saved Codex quota read and a PR's changed lines, the 30 minute age rule,
# and every way it cannot decide (exit 2, the caller requests anyway). Driven
# through its command line with a fake `gh` and a pinned clock.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/state"
n=1800000000
export SA_NOW=$n PATH="$tmp/bin:$PATH"
q=$tmp/state/quota.json log=$tmp/state/review-checks.jsonl
# A fake `gh`: `pr view` prints the changed lines the test wrote (no file: it fails), `repo view` a name.
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "repo view") echo owner/repo ;;
  "pr view") [ -f "$GH_LINES" ] && echo "${GH_HEAD:-$(git rev-parse HEAD)} $(cat "$GH_LINES")" || exit 1 ;;
  *) exit 2 ;;
esac
EOF
chmod +x "$tmp/bin/gh"
export GH_LINES=$tmp/lines
lines() { printf '%s\n' "$1" > "$GH_LINES"; }

# rd <5h remaining> <weekly remaining> <weeks until the weekly reset | null> [<minutes old>] [<extra on the instance>]
# writes a saved read with one codex instance named codex
rd() {
  jq -cn --argjson n "$n" --argjson h "$1" --argjson w "$2" --argjson r "$3" --argjson age "${4:-1}" --argjson x "${5:-{\}}" '
    {read_at: (($n - $age * 60) | todate), wake: null, floors: {}, providers: {codex: ({driver: "codex", status: "available", reason: null, auth: "ok", auth_reason: null,
      buckets: [{id: "session", window: "5h", remaining: $h, resets: "2026-11-30T21:00:00Z", resets_at: ($n + 3600)},
                {id: "week", window: "weekly", remaining: $w, resets: "x", resets_at: (if $r == null then null else ($n + ($r * 604800 | floor)) end)}]} + $x)}}' > "$q"
}
RC() { bash "$s/review-check.sh" --quota "$q" --fleet "$tmp/none.json" "$@"; }
last() { tail -n 1 "$log"; }
reset() { rm -f "$log" "$tmp/none.json"; }

# --- step 1: the floors --------------------------------------------------------------------------------
reset; lines 300; rd 0.5 0.8 null
out=$(RC 7); rc=$?
check_rc "a large diff with room left is requested" 0 "$rc"
check "and the log names the large step" '{"repo":"owner/repo","pr":7,"lines":300,"size":"large","instance":"codex","verdict":"request","step":"large"}' \
  "$(last | jq -c 'del(.at, .reason)')"
check "the log's time is the clock" "$(date -u -d "@$n" +%Y-%m-%dT%H:%M:%SZ)" "$(last | jq -r .at)"
check "stdout is one JSON object: the log line without its time and repo" "$(last | jq -cS 'del(.at, .repo, .pr)')" "$(jq -cS . <<<"$out")"
check "its keys are the decision's" '["verdict","step","reason","lines","size","instance"]' "$(jq -c 'keys_unsorted' <<<"$out")"

reset; lines 300; rd 0.05 0.8 null
out=$(RC 7); rc=$?
check_rc "a 5 hour bucket under its default floor 0.1 skips even a large diff" 1 "$rc"
check "the reason names the 5 hour floor and its reset" "5 hour bucket at 5% is under its 5 hour floor 10%, resets 2026-11-30T21:00:00Z" "$(jq -r .reason <<<"$out")"
check "logged as the floor step" 'skip floor' "$(last | jq -r '"\(.verdict) \(.step)"')"

reset; lines 300; rd 0.1 0.8 null
check_rc "a 5 hour bucket exactly at the floor is not under it" 0 "$(RC 7 >/dev/null; echo $?)"

reset; lines 300; rd 0.5 0.04 null
out=$(RC 7); rc=$?
check_rc "a weekly bucket under the default reserve 0.05 skips" 1 "$rc"
check "the reason names the weekly floor" "weekly bucket at 4% is under its weekly floor 5%" "$(jq -r .reason <<<"$out")"

reset; lines 300; rd 0.5 0.04 0.0001
check_rc "inside the hour before the weekly reset the reserve is 0: requested" 0 "$(RC 7 >/dev/null; echo $?)"

reset; lines 300; rd 0.2 0.8 null 1 '{"floors": {"five_hour": 0.3}}'
check_rc "an instance's own 5 hour floor is the one used" 1 "$(RC 7 >/dev/null; echo $?)"
reset; lines 300; rd 0.2 0.8 null
jq '.floors = {five_hour: 0.3}' "$q" > "$tmp/q2" && mv "$tmp/q2" "$q"
check_rc "and the read's top-level floor when it has none of its own" 1 "$(RC 7 >/dev/null; echo $?)"

# --- steps 2 and 3: size, then pace --------------------------------------------------------------------
reset; lines 270; rd 0.5 0.1 0.5
check "270 changed lines is large" 'request large' "$(RC 7 >/dev/null; last | jq -r '"\(.verdict) \(.step)"')"
reset; lines 269; rd 0.5 0.1 0.5
out=$(RC 7); rc=$?
check_rc "269 is small, and a weekly bucket behind pace (10% left, half the week to run) is skipped" 1 "$rc"
check "the reason says so" "small diff, 269 lines, and the weekly bucket at 10% is behind pace: not requested" "$(jq -r .reason <<<"$out")"
check "logged as small, pace" 'small skip pace' "$(last | jq -r '"\(.size) \(.verdict) \(.step)"')"

reset; lines 100; rd 0.5 0.8 0.5
out=$(RC 7); rc=$?
check_rc "a small diff with the weekly bucket ahead of pace is requested" 0 "$rc"
check "logged as the pace step" 'small request pace' "$(last | jq -r '"\(.size) \(.verdict) \(.step)"')"
reset; lines 100; rd 0.5 0.5 0.5
check_rc "remaining exactly at the share of the week left is not behind" 0 "$(RC 7 >/dev/null; echo $?)"
reset; lines 100; rd 0.5 0.2 null
check_rc "a weekly bucket with no reset time counts as on pace: requested" 0 "$(RC 7 >/dev/null; echo $?)"

# --- step 4: a request the reading says would be refused --------------------------------------------------
reset; lines 300; rd 0.5 0 0.0001
out=$(RC 7); rc=$?
check_rc "a weekly bucket at 0 (reserve 0 in the last hour) is no request" 1 "$rc"
check "the reason is the guard's" "weekly bucket at 0: a request would be refused" "$(jq -r .reason <<<"$out")"
check "logged as the refused step" 'skip refused' "$(last | jq -r '"\(.verdict) \(.step)"')"
reset; lines 300; rd 0 0.8 null 1 '{"floors": {"five_hour": 0}}'
check "a 5 hour bucket at 0 under a floor of 0 is refused too" "5 hour bucket at 0: a request would be refused" "$(RC 7 | jq -r .reason)"

# --- the read's age ------------------------------------------------------------------------------------------
codex_out='{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":10,"windowDurationMins":300,"resetsAt":1800003600},"secondary":{"usedPercent":20,"windowDurationMins":10080,"resetsAt":1800400000}}}}'
printf '%s\n' "$codex_out" > "$tmp/codex.out"
jq -n --arg c "cat $tmp/codex.out" '{providers: {codex: {driver: "codex", quota_command: $c}}}' > "$tmp/fleet.json"
FC() { bash "$s/review-check.sh" --quota "$q" --fleet "$tmp/fleet.json" "$@"; }

reset; lines 300; rd 0.5 0.02 null 29
out=$(FC 7); rc=$?
check_rc "a read 29 minutes old is used as saved (its weekly 2% is under the floor)" 1 "$rc"
reset; lines 300; rd 0.5 0.02 null 31
before=$(cat "$q")
out=$(FC 7); rc=$?
check_rc "a read 31 minutes old is replaced by a fresh one (its weekly is 80%)" 0 "$rc"
check "the fresh read is not saved over the old one" "$before" "$(cat "$q")"
check "and the decision is logged" 'request large' "$(last | jq -r '"\(.verdict) \(.step)"')"
reset; lines 300; rm -f "$q"
check_rc "no saved read takes a fresh one from the fleet file" 0 "$(FC 7 >/dev/null; echo $?)"

# --- every way it cannot decide: exit 2, logged as unchecked -------------------------------------------------------
reset; lines 300; rm -f "$q"
out=$(RC 7); rc=$?
check_rc "no saved read and no fleet file cannot decide" 2 "$rc"
check "the reason names both" "no quota read under 30 minutes old at $q and no fleet file at $tmp/none.json to take one" "$(jq -r .reason <<<"$out")"
check "and is logged as unchecked" 'unchecked null' "$(last | jq -r '"\(.verdict) \(.step)"')"
check "stdout is {verdict, reason} alone" '["verdict","reason"]' "$(jq -c 'keys_unsorted' <<<"$out")"

reset; lines 300; rd 0.5 0.8 null 40
jq -n '{providers: {codex: {driver: "codex", quota_command: "exit 1"}}}' > "$tmp/bad-fleet.json"
out=$(bash "$s/review-check.sh" --quota "$q" --fleet "$tmp/bad-fleet.json" 7); rc=$?
check_rc "a stale read whose fresh read failed cannot decide" 2 "$rc"
check "the reason names the instance and why" "codex quota unread: quota command exited 1" "$(jq -r .reason <<<"$out")"

reset; lines 300; rd 0.5 0.8 null
jq '.providers.cx2 = .providers.codex | .providers.claude = {driver: "claude", status: "available", buckets: []}' "$q" > "$tmp/q2" && mv "$tmp/q2" "$q"
out=$(RC 7); rc=$?
check_rc "two codex instances and none named cannot decide" 2 "$rc"
check "the reason names them" "several available codex instances in the quota read (codex, cx2): name one with --instance" "$(jq -r .reason <<<"$out")"
check_rc "--instance names one" 0 "$(RC --instance cx2 7 >/dev/null; echo $?)"
check "and the log carries it" cx2 "$(last | jq -r .instance)"
out=$(RC --instance claude 7); rc=$?
check_rc "naming an instance that is no codex one cannot decide" 2 "$rc"

reset; lines 300; rd 0.5 0.8 null
jq '.providers.cx2 = .providers.codex | .providers.cx2.status = "unknown" | .providers.cx2.reason = "quota command exited 1"' "$q" > "$tmp/q2" && mv "$tmp/q2" "$q"
out=$(RC 7); rc=$?
check_rc "two codex instances with one unavailable choose the available one" 0 "$rc"
check "the log carries it" codex "$(last | jq -r .instance)"
out=$(RC --instance cx2 7); rc=$?
check_rc "naming the unavailable one cannot decide" 2 "$rc"
check "and says why it is unread" "cx2 quota unread: quota command exited 1" "$(jq -r .reason <<<"$out")"

reset; lines 300; rd 0.5 0.8 null
jq 'del(.providers.codex) | .providers.claude = {driver: "claude", status: "available", buckets: []}' "$q" > "$tmp/q2" && mv "$tmp/q2" "$q"
check_rc "a read with no codex instance cannot decide" 2 "$(RC 7 >/dev/null; echo $?)"

reset; rm -f "$GH_LINES"; rd 0.5 0.8 null
out=$(RC 7); rc=$?
check_rc "a PR whose size gh cannot read cannot decide" 2 "$rc"
check "and says so" "cannot read PR 7's changed lines with gh" "$(jq -r .reason <<<"$out")"

check_rc "a missing PR number is usage" 2 "$(bash "$s/review-check.sh" --quota "$q" >/dev/null 2>&1; echo $?)"
check_rc "a PR that is no number is usage" 2 "$(bash "$s/review-check.sh" --quota "$q" abc >/dev/null 2>&1; echo $?)"

# a log folder that does not exist is skipped, not made
lines 300; rd 0.5 0.8 null
check_rc "a log folder that is absent changes nothing" 0 "$(RC --log "$tmp/nowhere/log.jsonl" 7 >/dev/null; echo $?)"
check "and is not created" absent "$([ -e "$tmp/nowhere" ] && echo present || echo absent)"

# The host answering for the previous head just after a push: no reading, so ship requests.
reset; lines 100; rd 0.5 0.8 null
out=$(GH_HEAD=0000000000000000000000000000000000000000 RC 7); rc=$?
check_rc "a PR head other than the checkout's cannot decide" 2 "$rc"
check "and says the host may not have the push yet" true "$(jq -r '.reason | test("not the checkout")' <<<"$out")"

finish
