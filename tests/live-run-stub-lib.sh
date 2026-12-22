#!/usr/bin/env bash
# More of the fake tools of tests/live-run-lib.sh, written into its $T/bin: the
# fake `npx`, and the audit path's routes of the fake `gh` and plays of the
# fake `claude`, each a file that stub sources. Sourced by tests/live-run-lib.sh,
# never run.
cat > "$T/bin/npx" <<'NPX'
#!/usr/bin/env bash
# `skills add <source> --skill <k> ...`: logs its arguments, then installs <k>
# into the working directory and records <source>'s `#<ref>` in the lock; a
# skill named in $LIVE_STUB/npx-fails fails instead, and one in
# $LIVE_STUB/npx-noop exits 0 having installed nothing; with
# $LIVE_STUB/npx-locks it leaves the index locked, as a crashed git would.
S=$LIVE_STUB
printf '%s\n' "$*" >> "$S/npx.log"
[ "$1" != -y ] || shift
src=$3 k=$5
! grep -qxF "$k" "$S/npx-fails" 2>/dev/null || { echo "install of $k failed"; exit 1; }
! grep -qxF "$k" "$S/npx-noop" 2>/dev/null || exit 0
dir=.claude/skills
[[ " $* " != *" --agent codex "* ]] || dir=.agents/skills
mkdir -p "$dir/$k" && echo "$src" > "$dir/$k/SKILL.md"
jq --arg k "$k" --arg r "${src##*#}" '.skills[$k] = {ref: $r}' skills-lock.json > lock && mv lock skills-lock.json
[ ! -e "$S/npx-locks" ] || touch .git/index.lock
NPX

# A PR the driver opens for the contributor: numbered from 101 in order, its head
# listed among the branches and fetchable as refs/pull/<n>/head, as GitHub makes
# it. A reset of main is logged in writes alone.
cat > "$T/bin/audit-gh" <<'GH'
case "$method $path" in
  # A reset of main refused once per line left, then the host answers again.
  "PATCH git/refs/heads/main") [ ! -s "$S/main-reset-fails" ] || { sed -i 1d "$S/main-reset-fails"; exit 1; } ;;
  "POST pulls") m=$(( $(jq length "$S/pulls.json") + 101 )) h=$(field head)
    git -C "$S/origin.git" update-ref "refs/pull/$m/head" "refs/heads/$h" || exit 1
    jq --argjson m "$m" --arg h "$h" --arg b "$(field base)" --arg body "$body" \
      '. + [{number: $m, state: "open", head: {ref: $h}, base: $b, body: $body}]' "$S/pulls.json" > "$S/p" \
      && mv "$S/p" "$S/pulls.json"
    echo "$h" >> "$S/branches"; jq -n --argjson m "$m" '{number: $m}' | out ;;
esac
GH

# The audit's plays, on the Run file ship-audit-pr-<pr>: held at the merge gate;
# merged on the owner's word with a human admission and its worktree and branch
# removed; merged leaving them (audit-leaves); or held with the issue claimed.
cat > "$T/bin/audit-plays" <<'PLAYS'
pr=${n#audit-pr-}
case $play in
  audit-gate) phases 8 9 > "$run"; reply='At the merge gate.' ;;
  audit-claims) phases 8 9 > "$run"; f=$(ls "$S"/issues/*.json | sort -V | tail -n 1)
    jq '.assignees = [{login: "agent"}]' "$f" > "$S/i" && mv "$S/i" "$f" ;;
  audit-merges|audit-leaves) { phases 9 10; printf '\n## Merge admission\n- 10:12 abc1234 human\n'; } > "$run"
    jq --argjson m "$pr" 'map(if .number == $m then .state = "closed" | .merged = true else . end)' "$S/pulls.json" > "$S/p" \
      && mv "$S/p" "$S/pulls.json"
    [ "$play" = audit-merges ] || git worktree add -q -b "$(jq -r --argjson m "$pr" '.[] | select(.number == $m) | .head.ref' \
      "$S/pulls.json")" ".claude/worktrees/$n" ;;
esac
PLAYS

# Sets play: the next line of the script, or, where the test wrote
# $LIVE_STUB/plays/<path>-<attempt>, that file's, since paths side by side reach
# the script in no fixed order. `meet:<play>` plays <play> only once another
# session has met too, else no-reply, so it passes only beside another path.
cat > "$T/bin/next-play" <<'PLAY'
who=$(jq -r '.body | capture("live-run: \\S*?-(?<w>[a-z][a-z-]*-[12]) ").w' "$S/issues/$n.json" 2>/dev/null)
if [ -f "$S/plays/$who" ]; then play=$(cat "$S/plays/$who")
else play=$(head -n 1 "$S/script"); tail -n +2 "$S/script" > "$S/s"; mv "$S/s" "$S/script"; fi
if [[ $play = meet:* ]]; then
  want=${play#meet:}; mkdir -p "$S/met"; touch "$S/met/$who"; play=no-reply
  for _ in $(seq 50); do [ "$(ls "$S/met" | wc -l)" -lt 2 ] || { play=$want; break; }; sleep 0.1; done
fi
# after-hang: the runtime fails, once another path's session hangs with its PR open.
if [ "$play" = after-hang ]; then
  play=auth
  for _ in $(seq 100); do ! ls "$S"/hung-* >/dev/null 2>&1 || break; sleep 0.1; done
fi
PLAY
