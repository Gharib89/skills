#!/usr/bin/env bash
# audit-ledger's lock on a shared machine resource, driven at its command line
# by two audits in two checkouts: acquire, release, contention (a wait that
# ends when the holder releases, and one that runs past its bound), a stale
# lock left by a dead session, and the clean that releases what is still held.
# A real `perl` process stands in for a session that dies.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/audit-ledger-lib.sh
export XDG_STATE_HOME=$work/state
locks=$work/state/ship/locks
repo2=$work/repo2; rec2=$work/rec2
mkdir -p "$rec2/ship-audit-pr-10"; : > "$rec2/ship-audit-pr-10/run.md"
git init -q "$repo2"; repo2=$(cd "$repo2" && pwd -P)
a() { ( cd "$repo" && bash "$mech" "$@" --issue audit-pr-9 --scratchpad "$rec" 2>"$work/err" ); }
b() { ( cd "$repo2" && bash "$mech" "$@" --issue audit-pr-10 --scratchpad "$rec2" 2>"$work/err" ); }
entry() { jq -c --arg i "$2" '[.entries[] | select(.id == $i) | .removed]' "$1/ledger.json"; }

out=$(a lock supabase); rc=$?
check_rc "a free lock is taken" 0 "$rc"
check "the holder names the audit and its worktree" "audit-pr-9 $repo" "$(jq -r '"\(.run) \(.worktree)"' "$locks/supabase/holder.json")"
check "the lock is a ledger entry, not yet removed" '[false]' "$(entry "$rec/ship-audit-pr-9" lock:supabase)"
out=$(a lock supabase); rc=$?
check_rc "the audit holding a lock takes it again" 0 "$rc"

out=$(b lock supabase --wait 1); rc=$?
check_rc "a lock another live audit holds refuses past the bound" 1 "$rc"
check "the refusal names the holder" "audit-pr-9 $repo" "$(jq -r '.holder | "\(.run) \(.worktree)"' <<<"$out")"
check "stderr names the holder for the owner" 1 "$(grep -c "audit-pr-9" "$work/err")"
out=$(b unlock supabase); rc=$?
check_rc "an audit cannot release a lock it does not hold" 1 "$rc"

out=$(a unlock supabase); rc=$?
check_rc "the holder releases its lock" 0 "$rc"
check "the released lock is gone" no "$([ -e "$locks/supabase" ] && echo yes || echo no)"
check "the release marks the ledger entry removed" '[true]' "$(entry "$rec/ship-audit-pr-9" lock:supabase)"

# A second audit waits while the lock is held, and takes it once released.
a lock emulator >/dev/null
( sleep 2; cd "$repo" && bash "$mech" unlock emulator --issue audit-pr-9 --scratchpad "$rec" >/dev/null 2>&1 ) &
out=$(b lock emulator --wait 30); rc=$?
check_rc "a waiting audit takes the lock once it is released" 0 "$rc"
check "it says it waited" true "$(jq '.waited > 0' <<<"$out")"
check "it is now the holder" audit-pr-10 "$(jq -r .run "$locks/emulator/holder.json")"

# clean releases a lock the audit still holds, and leaves another audit's alone.
a lock db >/dev/null
out=$(b clean); rc=$?
check_rc "clean releases the audit's lock" 0 "$rc"
check "clean names the lock removed" true "$(jq '.removed | index("lock:emulator") != null' <<<"$out")"
check "the released lock is gone after clean" no "$([ -e "$locks/emulator" ] && echo yes || echo no)"
check "another audit's lock stays" audit-pr-9 "$(jq -r .run "$locks/db/holder.json")"
a unlock db >/dev/null

# ps that cannot read a start time, for the cases below.
mkdir -p "$work/nops"
printf '#!/usr/bin/env bash\ncase " $* " in *" lstart= "*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v ps)" > "$work/nops/ps"
chmod +x "$work/nops/ps"

# A stale lock: its session (perl here, the first ancestor that is no shell)
# died without releasing it.
perl -e 'system(@ARGV) == 0 or exit 1; sleep 60' bash -c "cd '$repo' && bash '$mech' lock db --issue audit-pr-9 --scratchpad '$rec'" >/dev/null 2>&1 &
holder=$!
for _ in $(seq 50); do [ -f "$locks/db/holder.json" ] && break; sleep 0.1; done
check "the session recorded is the first ancestor that is no shell" "$holder" "$(jq -r .session_pid "$locks/db/holder.json")"
out=$(b lock db --wait 1); rc=$?
check_rc "a live session's lock holds" 1 "$rc"
out=$(TZ=Pacific/Kiritimati b lock db --wait 1); rc=$?
check_rc "a waiter in another time zone still sees the session live" 1 "$rc"
out=$( cd "$repo2" && PATH=$work/nops:$PATH bash "$mech" lock db --wait 1 --issue audit-pr-10 --scratchpad "$rec2" 2>/dev/null ); rc=$?
check_rc "a waiter whose ps cannot read start times is a tooling error" 2 "$rc"
check "a broken ps never breaks a live lock" audit-pr-9 "$(jq -r .run "$locks/db/holder.json")"
kill "$holder"; wait "$holder" 2>/dev/null
out=$(b lock db --wait 1); rc=$?
check_rc "a dead session's lock is broken and taken" 0 "$rc"
check "the answer names the stale holder it broke" audit-pr-9 "$(jq -r .broke.run <<<"$out")"

# A breaker that died inside its break leaves the lock to the bound: no spin.
mkdir -p "$locks/gone.break"; a lock gone >/dev/null
jq '.session_pid = "999999"' "$locks/gone/holder.json" > "$work/h" && mv "$work/h" "$locks/gone/holder.json"
out=$( cd "$repo2" && timeout 10 bash "$mech" lock gone --wait 1 --issue audit-pr-10 --scratchpad "$rec2" 2>/dev/null ); rc=$?
check_rc "a stale lock with a breaker's leftover refuses at the bound" 1 "$rc"
check "the refusal names the holder" true "$(jq '.error | startswith("lock gone is held by audit audit-pr-9")' <<<"$out")"
touch -d '45 seconds ago' "$locks/gone.break"
out=$( cd "$repo2" && timeout 10 bash "$mech" lock gone --wait 1 --issue audit-pr-10 --scratchpad "$rec2" 2>/dev/null ); rc=$?
check_rc "a breaker's leftover under a minute old still holds" 1 "$rc"
touch -d '90 seconds ago' "$locks/gone.break"
out=$( cd "$repo2" && timeout 10 bash "$mech" lock gone --wait 1 --issue audit-pr-10 --scratchpad "$rec2" 2>/dev/null ); rc=$?
check_rc "a breaker's leftover a minute old is cleared and the stale lock taken" 0 "$rc"
check "the leftover is gone" false "$([ -d "$locks/gone.break" ] && echo true || echo false)"
# A lock dir its taker never wrote a holder into: fresh, it is being written;
# a minute old, its taker died.
mkdir "$locks/orphan"
out=$(b lock orphan --wait 1); rc=$?
check_rc "a fresh lock with no holder file holds" 1 "$rc"
touch -d '90 seconds ago' "$locks/orphan"
out=$(b lock orphan --wait 1); rc=$?
check_rc "a lock with no holder file for a minute is broken" 0 "$rc"

# A session whose start time cannot be read takes no lock: an empty start
# would read as stale to every waiter.
out=$( cd "$repo" && PATH=$work/nops:$PATH bash "$mech" lock nostart --issue audit-pr-9 --scratchpad "$rec" 2>/dev/null ); rc=$?
check_rc "a ps that cannot read start times is a tooling error" 2 "$rc"
check "the refusal says ps cannot read a start time" true "$(jq '.error | startswith("ps cannot read a process start time")' <<<"$out")"
check "no lock is left behind" false "$([ -d "$locks/nostart" ] && echo true || echo false)"
# ps that reads a start time for this script (bash) but not for its session:
# the lock it made is removed, not left with an empty start. Assumes the
# session found is no bash (pid 1 is not reached through shells alone).
mkdir -p "$work/nosession"
printf '#!/usr/bin/env bash\nr=%s\ncase " $* " in *" lstart= "*) [ "$("$r" -o comm= -p "${@: -1}")" = bash ] || exit 1 ;; esac\nexec "$r" "$@"\n' "$(command -v ps)" > "$work/nosession/ps"
chmod +x "$work/nosession/ps"
out=$( cd "$repo" && PATH=$work/nosession:$PATH bash "$mech" lock nostart --issue audit-pr-9 --scratchpad "$rec" 2>/dev/null ); rc=$?
check_rc "an unreadable start of the session is a tooling error" 2 "$rc"
check "the refusal names the session" true "$(jq '.error | startswith("cannot read the start time of session")' <<<"$out")"
check "the lock it made is removed" false "$([ -d "$locks/nostart" ] && echo true || echo false)"

out=$(a lock ../etc); rc=$?
check_rc "a resource name that is not a plain word is a usage error" 2 "$rc"
finish
