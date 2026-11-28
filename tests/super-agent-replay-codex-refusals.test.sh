#!/usr/bin/env bash
# Replay: on 23 Nov Codex answered review requests with its usage-limit notice
# while the 5 hour window sat at 100% used (issue #1392), each a ship round spent
# on a reviewer that could not answer. The fixture is hand-built: the saved quota read the super agent keeps,
# with the codex 5 hour bucket at remaining 0. Fixed: `review-check` skips and
# logs the skip, and a ship profile's `Quota-check:` naming it makes
# `request-review` post nothing and exit 3 (not reviewed: quota), so the fallback
# reviewer is driven in the same run.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

check_sh=$PWD/skills/super-agent/scripts/review-check.sh
mech=$PWD/skills/ship-run/scripts/request-review.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/state" "$work/repo/docs/agents"
n=1800000000
export SA_NOW=$n PATH="$work/bin:$PATH"
printf '#!/usr/bin/env bash\ncase "$1 $2" in "repo view") echo owner/repo ;; "pr view") echo "$(git rev-parse -q --verify HEAD || echo none) 300" ;; *) exit 2 ;; esac\n' > "$work/bin/gh"
chmod +x "$work/bin/gh"

jq -cn --argjson n "$n" '{read_at: (($n - 120) | todate), wake: null, floors: {}, providers: {codex: {driver: "codex", status: "available",
  reason: null, auth: "ok", auth_reason: null, buckets: [
    {id: "session", window: "5h", remaining: 0, resets: "2026-11-23T21:00:00Z", resets_at: ($n + 7200)},
    {id: "week", window: "weekly", remaining: 0.45, resets: "x", resets_at: ($n + 302400)}]}}}' > "$work/state/quota.json"
log=$work/state/review-checks.jsonl

out=$(bash "$check_sh" --quota "$work/state/quota.json" --fleet "$work/none.json" 7); rc=$?
check_rc "review-check skips a request the 5 hour window at 100% used would refuse" 1 "$rc"
check "the reason names the 5 hour floor and its reset" \
  "5 hour bucket at 0% is under its 5 hour floor 10%, resets 2026-11-23T21:00:00Z" "$(jq -r .reason <<<"$out")"
check "the skip is logged" 'skip floor large 300' "$(jq -r '"\(.verdict) \(.step) \(.size) \(.lines)"' "$log")"

# The same read, through the profile that names the check: request-review posts nothing.
git -C "$work/repo" init -q
git -C "$work/repo" remote add origin https://github.com/owner/repo.git
cat > "$work/repo/docs/agents/ship.md" <<EOF
## Reviewers

### codex

Login: chatgpt-codex-connector[bot]
Trigger: on-request
Request: comment @codex review
Workflow: native codex
Cap: 1
Gating: no
Fallback-for: None.
Quota-check: bash $check_sh --quota $work/state/quota.json --fleet $work/none.json

## Coding standards
EOF
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh
mkdir -p "$SHIP_FAKE"
out=$(cd "$work/repo" && bash "$mech" 7 --reviewer codex); rc=$?
check_rc "request-review exits 3 on the declined round" 3 "$rc"
check "not reviewed: quota, nothing requested" 'false quota' "$(jq -r '"\(.requested) \(.not_reviewed)"' <<<"$out")"
check "no call reached the host" '' "$(cat "$SHIP_FAKE/calls" 2>/dev/null)"
check "the check's own answer, its JSON line, rides the answer as the line" "$(jq -r '.reason' "$log" | tail -n 1)" "$(jq -r '.check.line | fromjson | .reason' <<<"$out")"

finish
