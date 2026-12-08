#!/usr/bin/env bash
# #1483: a comment-transport reviewer's trigger phrase in a PR body, PR comment
# or thread reply starts a review round no poll waits for, so the writers that
# post those (open-pr, update-pr-body, comment-pr, reply-thread, post-thread) refuse a text
# carrying one, read from the profile's `## Reviewers`, before any host write.
# The match is a case-insensitive substring, as the review workflow's own
# `contains()` matches, so a code span does not shield it. `request-review`
# still posts the phrase. Over the Host fake, in a throwaway checkout whose
# pushes land in a local bare repo.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh

scripts=$PWD/skills/ship-run/scripts
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
repo=$work/repo bare=$work/origin.git
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh XDG_STATE_HOME=$work/state
mkdir -p "$SHIP_FAKE"
g() { git -c user.name=t -c user.email=t@t -c init.defaultBranch=main "$@"; }
{
  g init -q --bare "$bare"
  g init -q "$repo"
  git -C "$repo" remote add origin https://github.com/owner/repo.git
  git -C "$repo" config "url.$bare.pushInsteadOf" https://github.com/owner/repo.git
  g -C "$repo" commit -q --allow-empty -m init
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  git -C "$repo" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  g -C "$repo" checkout -q -b feat/thing-7
} >/dev/null 2>&1 || { echo "fixture setup failed" >&2; exit 2; }
mkdir -p "$repo/docs/agents"
cat > "$repo/docs/agents/ship.md" <<'EOF'
## Reviewers

### claude

Login: claude[bot]
Trigger: on-request
Request: comment @claude
Workflow: .github/workflows/claude-review.yml
Cap: 2

### codex

Login: chatgpt-codex-connector[bot]
Trigger: on-request
Request: comment @codex review
Workflow: native codex
Cap: 2

### copilot

Login: copilot-pull-request-reviewer[bot]
Trigger: on-request
Request: None.
Cap: 2

## Coding standards
EOF

reset() { rm -f "$SHIP_FAKE"/*; printf 'null\n' > "$SHIP_FAKE/host_pr_for_branch.1.json"
  printf '{"number":7,"body":"## Summary\\n\\nx\\n","head_sha":"x","url":"u"}\n' > "$SHIP_FAKE/host_pr_get.1.json"; }
writes() { cat "$SHIP_FAKE/calls" 2>/dev/null | grep -cE '^host_pr_(comment|reply_thread|thread_create|set_body|create)'; }
body() { printf '%s\n' "$1" > "$work/body.md"; }
run() { out=$(cd "$repo" && bash "$scripts/$1" "${@:2}" 2>/dev/null); rc=$?; }
refused() { # <case> <phrase>
  check_rc "$1: exits 1" 1 "$rc"
  check "$1: names the phrase and the way out" yes \
    "$(jq -r --arg p "$2" '.error | if (contains($p) and contains("without the @")) then "yes" else "no" end' <<<"$out")"
  check "$1: makes no host write" 0 "$(writes)"
}

for w in 'comment-pr.sh 7 --body-file' 'reply-thread.sh 7 T1 --body-file' 'post-thread.sh 7 src/app.ts 3 --body-file' 'update-pr-body.sh 7 --section Review --body-file'; do
  read -ra a <<<"$w"
  reset; body 'Fixed in abc; thanks @claude.'; run "${a[@]}" "$work/body.md"
  refused "${a[0]} with @claude" '@claude'
  reset; body 'Round 2: `@Codex Review` found nothing.'; run "${a[@]}" "$work/body.md"
  refused "${a[0]} with the phrase in another case, inside a code span" '@codex review'
done

reset; body $'## Summary\nAsk @claude for a round.'
run open-pr.sh 7 --title 'fix: a thing' --body-file "$work/body.md"
refused "open-pr with @claude" '@claude'
check "open-pr pushes nothing" no "$(git -C "$bare" rev-parse -q --verify refs/heads/feat/thing-7 >/dev/null && echo yes || echo no)"

reset; body 'claude round 1: clean; codex review: clean; copilot asked @someone.'
run comment-pr.sh 7 --body-file "$work/body.md"
check_rc "names without the @ post" 0 "$rc"
check "and write once" 1 "$(writes)"

reset; run request-review.sh 7 --reviewer claude
check_rc "request-review still posts the phrase" 0 "$rc"
check "with one comment" 1 "$(writes)"

# A profile that exists but cannot be read is no verdict: the write stops.
if [ "$(id -u)" != 0 ]; then
  chmod 000 "$repo/docs/agents/ship.md"
  reset; body 'a plain line'
  run comment-pr.sh 7 --body-file "$work/body.md"
  chmod 644 "$repo/docs/agents/ship.md"
  check_rc "an unreadable profile: exits 2" 2 "$rc"
  check "and makes no host write" 0 "$(writes)"
else
  skipped "an unreadable profile: root reads a mode-000 file"
fi

finish
