# The waiting list's pass of `reconcile`, sourced by it: a row whose issue closed is
# dropped, and a row is ready when: it has no `--after` blocker or the blocker merged (its
# entry `merged` or `settled`, or, with no such entry, its issue closed and not as not
# planned); for a ship row (its issue labelled `ready-for-agent`, as `launch` reads it),
# GitHub lists no open `blocked_by` edge on its issue (`sa_open_blockers`); and
# its repo is under its ship cap, `max_ships` in the fleet file's `repos`, 3 without one,
# counting its open entries and the ready rows ahead. A task's row (`task:<slug>`) is
# ready on every pass. It reads and writes the
# caller's $doc, $errors and $fleet, and leaves $ready and $dropped.

# shellcheck disable=SC2154  # doc, errors, fleet and the sa_jq_* helpers come from reconcile.sh and _lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/blockers.sh" || sa_tooling "cannot source lib/blockers.sh"

# The issue read and its error row, shared by `parents.sh` and `answer.sh` too.
issue_read() { gh api "repos/$1/issues/$2" 2>/dev/null </dev/null; } # <owner/name> <number>
unreadable() { errors=$(jq -c --arg k "$1" --arg d "$2" '. + [{key: $k, kind: "issue-unreadable", detail: {key: $d}}]' <<<"$errors"); } # <row key> <the key that failed to read>

reconcile_waiting() {
  local key repo issue state after blocker bstate blockers max used row
  ready='[]' dropped='[]'
  while IFS= read -r row; do
    key=$(jq -r .key <<<"$row") repo=$(jq -r .repo <<<"$row")
    # a task's row has no issue: it is ready on each pass with its place flags, and its relaunch places it again
    case $key in task:*) ready=$(jq -c --argjson r "$row" '. + [$r | {key, order, after, reason, since, ask, repo, skill} + ($r | {gpu, account, areas, exclude} | with_entries(select(.value != null)))]' <<<"$ready"); continue ;; esac
    issue=$(issue_read "$repo" "$(jq -r .number <<<"$row")") || issue=''
    # an issue with no labels array is a partial read: whether it is a ship is unknown
    state=$(jq -r 'select((.labels | type) == "array") | .state // empty' <<<"$issue" 2>/dev/null)
    if [ -z "$state" ]; then unreadable "$key" "$key"; continue; fi
    if [ "$state" = closed ]; then
      doc=$(jq -c --arg k "$key" "$sa_jq_norm"'.waiting |= map(select((.key | norm_repo) != ($k | norm_repo)))' <<<"$doc")
      dropped=$(jq -c --arg k "$key" '. + [{key: $k, reason: "issue-closed"}]' <<<"$dropped"); continue
    fi
    after=$(jq -r '.after // empty' <<<"$row")
    if [ -n "$after" ] && ! jq -e --arg k "$after" "$sa_jq_norm"'[.entries[] | select(.key | norm_repo == ($k | norm_repo)) | .stage] | any(IN("merged", "settled"))' <<<"$doc" >/dev/null; then
      blocker=$(issue_read "${after%#*}" "${after##*#}") || blocker=''
      bstate=$(jq -r '.state // empty' <<<"$blocker" 2>/dev/null)
      if [ -z "$bstate" ]; then unreadable "$key" "$after"; continue; fi
      # A closed issue means merged unless it was closed as not planned.
      [ "$bstate" = closed ] && [ "$(jq -r '.state_reason // empty' <<<"$blocker")" != not_planned ] || continue
    fi
    # GitHub's own open blocked_by edges hold a ship row too, whatever `--after` says:
    # `launch` holds only a ship, read from the labels as it reads them
    if jq -e "$sa_jq_kind"'[.labels[]?.name] | label_kind == "ship"' <<<"$issue" >/dev/null 2>&1; then # read-checked: its state was read above
      blockers=$(sa_open_blockers "$repo" "$(jq -r .number <<<"$row")") || { unreadable "$key" "$key"; continue; }
      [ "$blockers" = '[]' ] || continue
    fi
    max=$([ -z "$fleet" ] || jq -r --arg r "$repo" "$sa_jq_norm"'[(.repos // {}) | to_entries[] | select(.key | norm_repo == ($r | norm_repo)) | .value.max_ships] | first // empty' "$fleet")
    used=$(jq -r --arg r "$repo" --argjson ready "$ready" "$sa_jq_open$sa_jq_norm"'[.entries[] | select(is_open and ((.repo // "") | norm_repo) == ($r | norm_repo))] | length + ([$ready[] | select(.repo | norm_repo == ($r | norm_repo))] | length)' <<<"$doc")
    [ "$used" -lt "${max:-3}" ] || continue
    ready=$(jq -c --argjson r "$row" '. + [$r | {key, repo, order, after, reason, since}]' <<<"$ready")
  done < <(jq -c "$sa_jq_waiting"'waiting_list[]' <<<"$doc")
  ready=$(jq -c 'map(if .key | startswith("task:") then . else del(.repo) end)' <<<"$ready")
}
