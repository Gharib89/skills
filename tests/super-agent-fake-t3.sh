#!/usr/bin/env bash
# The fake `t3`, which `sa_fake_install` (tests/super-agent-fake.sh) copies onto the
# test's PATH. Every call is logged to `$SA_FAKE/calls`.
#
# `environment list --json`: `environments.json` after a migration warning.
# `thread send <id> <msg>`: exit 1 for a thread with no file, else SA_T3_SEND_RC or SA_T3_RC.
# `connect publish [--disable]`: records enabled or disabled in `publish`, exits SA_T3_PUBLISH_RC (0).
# `connect status`: prints the indented line `Publish agent activity: <state>` (enabled until
# `publish` says otherwise), or SA_T3_STATUS_LINE indented in its place; exits SA_T3_STATUS_RC (0).
# `thread show <id> --json`: the migration warning, then `threads/<id>.json`.
# `thread list --project <id> --json`: `thread-list.json`, else no threads.
# `thread start <project> - --branch <b> ... --json`: exits SA_T3_START_RC when set,
# else starts a running thread `th-new-<n>` in a worktree named for its branch,
# keeps its message in `started/<id>.msg` and prints {threadId, projectId, runId}.
# With SA_T3_WORKTREE_AFTER=<n> its worktree path shows from the thread's n-th
# `thread show` on, as T3 creates the worktree after start returns; `never` never.
printf 't3 %s\n' "$*" >> "$SA_FAKE/calls"
warn() { printf '%s\n' '[09:53:24.008] WARN (#20): Database migration history diverges from this build. {' \
  "  divergent: [" "    '77:Repair (unknown to this build)'" "  ]" "}"; }
if [ "$1 $2" = "environment list" ]; then
  warn
  [ -f "$SA_FAKE/environments.json" ] || { echo "environment list failed" >&2; exit 1; }
  cat "$SA_FAKE/environments.json"; exit 0
fi
if [ "$1 $2" = "connect publish" ]; then
  [ "${SA_T3_PUBLISH_RC:-0}" = 0 ] || { echo "fake t3: publish failed" >&2; exit "$SA_T3_PUBLISH_RC"; }
  if [ "${3:-}" = --disable ]; then echo disabled > "$SA_FAKE/publish"; else echo enabled > "$SA_FAKE/publish"; fi
  exit 0
fi
if [ "$1 $2" = "connect status" ]; then
  # the real shape (t3 connect status, 2026-12-07): a header, then indented lines
  printf '%s\n' 'T3 Connect' '  Exposure: publish-only'
  if [ -n "${SA_T3_STATUS_LINE:-}" ]; then printf '  %s\n' "$SA_T3_STATUS_LINE"
  else printf '  Publish agent activity: %s\n' "$(cat "$SA_FAKE/publish" 2>/dev/null || echo enabled)"; fi
  exit "${SA_T3_STATUS_RC:-0}"
fi
if [ "$1 $2" = "thread send" ]; then
  [ -f "$SA_FAKE/threads/$3.json" ] || { echo "thread $3 not found" >&2; exit 1; }
  exit "${SA_T3_SEND_RC:-${SA_T3_RC:-0}}"
fi
if [ "$1 $2" = "thread list" ]; then
  if [ -f "$SA_FAKE/thread-list.json" ]; then cat "$SA_FAKE/thread-list.json"; else echo '[]'; fi
  exit 0
fi
if [ "$1 $2" = "thread start" ]; then
  msg=$(cat)
  [ "${SA_T3_START_RC:-0}" = 0 ] || { echo "fake t3: start failed" >&2; exit "$SA_T3_START_RC"; }
  project=$3 branch='' prev=''
  for a in "$@"; do [ "$prev" = --branch ] && branch=$a; prev=$a; done
  mkdir -p "$SA_FAKE/started"
  id=th-new-$(($(find "$SA_FAKE/started" -name '*.msg' | wc -l) + 1))
  printf '%s\n' "$msg" > "$SA_FAKE/started/$id.msg"
  jq -cn --arg id "$id" --arg p "$project" --arg b "$branch" --arg w "$SA_FAKE/wt/$branch" \
    '{thread: {threadId: $id, projectId: $p, status: "running", runCount: 1, pendingRequestCount: 0,
       worktreePath: $w, branch: $b, pullRequests: [], settled: false}, messages: []}' > "$SA_FAKE/threads/$id.json"
  if [ -n "${SA_T3_WORKTREE_AFTER:-}" ]; then
    mkdir -p "$SA_FAKE/late"; printf '%s %s\n' "$SA_T3_WORKTREE_AFTER" "$SA_FAKE/wt/$branch" > "$SA_FAKE/late/$id"
    jq -c '.thread.worktreePath = null' "$SA_FAKE/threads/$id.json" > "$SA_FAKE/late/$id.json" && mv "$SA_FAKE/late/$id.json" "$SA_FAKE/threads/$id.json"
  fi
  jq -cn --arg id "$id" --arg p "$project" '{threadId: $id, projectId: $p, runId: "r"}'
  exit 0
fi
[ "$1 $2" = "thread show" ] || { echo "fake t3: unsupported: $*" >&2; exit 2; }
id=$3
warn
f="$SA_FAKE/threads/$id.json"
# the real CLI's words for a deleted thread (t3 thread show on a missing id, 2026-12-08)
[ -f "$f" ] || { echo "Thread $id is no longer available." >&2; exit 1; }
if [ -f "$SA_FAKE/late/$id" ]; then
  read -r n w < "$SA_FAKE/late/$id"
  if [ "$n" != never ] && [ "$n" -le 1 ]; then
    jq -c --arg w "$w" '.thread.worktreePath = $w' "$f" > "$f.new" && mv "$f.new" "$f"; rm -f "$SA_FAKE/late/$id"
  elif [ "$n" != never ]; then printf '%s %s\n' "$((n - 1))" "$w" > "$SA_FAKE/late/$id"; fi
fi
cat "$f"
exit "${SA_T3_RC:-0}"
