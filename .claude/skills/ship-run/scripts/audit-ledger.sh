#!/usr/bin/env bash
# The audit ledger: what an audit run started or created on the machine, and
# the cleanup that removes it. Run from the audit's worktree, which is the
# worktree the snapshot reads and the teardown commands run in.
#
#   audit-ledger before|after|list|teardown <verification>|keep <entry>|clean [--closes <issue>] --issue <slug> [--scratchpad <dir>]
#
# before   snapshots the machine before the audit's first start: containers,
#          volumes and networks (`docker`), TCP listeners and the processes
#          whose working directory is inside the worktree (`lsof`), running
#          emulators (`adb devices`), and the worktree's untracked files
#          (`git ls-files --others --directory`, so an untracked directory is
#          one entry, and an ignored file such as an env file is one too). A second `before` is refused: it would reset the baseline.
# after    snapshots again, after each live check, and adds each item the
#          baseline lacked as an entry. A listing that failed at the baseline,
#          or fails now (no `docker`, a daemon that is down), adds nothing and is
#          named in `unavailable`, since everything would read as new. The
#          ledger script and the shells it runs under are never entries.
# teardown adds the items of a Verification's `Teardown:` line in the
#          worktree's profile, `<what> = <executable>[, <what>...]`: an item's
#          executable is a path from the worktree root, taking no arguments,
#          that undoes what the check created; a bare `<what>` has nothing that
#          undoes it. A Verification without the line adds nothing.
# keep     marks an entry kept, at the owner's choice (a secret saved to an env
#          file, a database the owner wants to keep): cleanup leaves it.
# list     prints the ledger.
# clean    removes every entry neither kept nor removed already: teardown
#          commands first (they may need the database still up), then
#          processes (only one still running the command line it was recorded
#          with), emulators, containers, networks, volumes and files; a
#          listener is removed when it is no longer listening once those are
#          gone. With `--closes <issue>`, the issue the PR closed: every
#          assignee is unassigned (the contributor run's claim) and the triage
#          role labels (ready-for-agent, ready-for-human, needs-triage,
#          needs-info) come off, read back after. The worktree and its branch
#          are `cleanup`'s, which runs after this.
#
# The ledger is `ledger.json` beside the Run file of `--issue`, under the root
# `--scratchpad` names as `run-file` takes it; no Run file there is a usage
# error. Each change is saved as it lands, so a clean cut short repeats no
# removal that already landed.
#
# stdout: before: {unavailable: [listing]}
#         after: {added: [entry id], unavailable: [listing]}
#         teardown: {added: [entry id]}
#         keep: {id, kept: true}
#         list: {entries: [{id, kind, name, detail, undo, source, kept, removed}]}
#         clean: {removed: [entry id, by this clean or an earlier one], kept: [entry id],
#                 cannot_undo: [{id, why}],
#                 issue: null | {number, unassigned: [login], labels_removed: [label], released,
#                                error: null | "<each failed read or write, with the host's answer>"}}
#   an entry id is `<kind>:<name>`: container:<id>, volume:<name>,
#   network:<name>, port:<port>, process:<pid>, emulator:<serial>,
#   file:<path from the worktree root>, teardown:<verification>:<what>
#   cannot_undo holds a bare teardown item (why: "no undo command") and each
#   removal that did not land, with its evidence
# exit: 0 done (clean: every removal landed and the issue read back released) · 1 refused, or a clean removal or issue step that did not land · 2 usage or tooling
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib.sh" || { printf '{"error":"cannot source _lib.sh"}\n'; exit 2; }
usage='usage: audit-ledger before|after|list|teardown <verification>|keep <entry>|clean [--closes <issue>] --issue <slug> [--scratchpad <dir>]'
ship_help "$usage" "$@"
ship_args "$usage" arg "$@"
verb=$1; shift
arg=
case $verb in
  teardown|keep) ship_args "$usage" arg "$@"; arg=$1; shift ;;
  before|after|list|clean) ;;
  *) ship_tooling "$usage" ;;
esac
id=; scratch=; closes=
while [ $# -gt 0 ]; do
  case $1 in
    --issue) ship_flag_value "$usage" "${2:-}"; id=$2; shift 2 ;;
    --scratchpad) ship_flag_value "$usage" "${2:-}"; scratch=$2; shift 2 ;;
    --closes) [ "$verb" = clean ] || ship_tooling "$usage"
      ship_flag_value "$usage" "${2:-}"; [[ $2 =~ ^[0-9]+$ ]] || ship_tooling "$usage"; closes=$2; shift 2 ;;
    *) ship_tooling "$usage" ;;
  esac
done
[ -n "$id" ] || ship_tooling "$usage"
ship_run_record --issue "$id" "$scratch"
file=$root/ship-$id/ledger.json
tmp=; log=
trap 'rm -f ${tmp:+"$tmp"} ${log:+"$log"}' EXIT
wt=$(git rev-parse --show-toplevel 2>/dev/null) && wt=$(cd "$wt" && pwd -P) || ship_tooling "not inside a git checkout"

[ -f "$file" ] && { ledger=$(cat "$file") || ship_tooling "cannot read $file"; } || ledger='{"before": null, "entries": []}'
jq -e 'type == "object" and has("before") and (.entries | type == "array")' <<<"$ledger" >/dev/null 2>&1 \
  || ship_tooling "$file is not an audit ledger: want an object with before and entries"
# A jq step that failed leaves `ledger` empty or broken: never write that over
# the file.
save() {
  jq -e 'type == "object"' <<<"$ledger" >/dev/null 2>&1 || ship_tooling "a ledger update failed: $file left as it was"
  tmp=$(mktemp "$file.XXXXXX") && printf '%s\n' "$ledger" > "$tmp" && mv "$tmp" "$file" || ship_tooling "cannot write $file"
}

# The pids never to record: this script, every shell above it and every
# subshell below it, all with the worktree as their cwd. `ours <pid>` is true
# for one of those: its own chain reaches this script, or this script's reaches it.
self=" $$ "
p=$$
while p=$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ') && [ -n "$p" ] && [ "$p" -gt 1 ]; do self="$self$p "; done
ours() {
  local q=$1
  case $self in *" $q "*) return 0 ;; esac
  while q=$(ps -o ppid= -p "$q" 2>/dev/null | tr -d ' ') && [ -n "$q" ] && [ "$q" -gt 1 ]; do
    [ "$q" != $$ ] || return 0
  done
  return 1
}

# lsof -F p/c/n records as `<pid>\t<command>\t<name>` lines. lsof exits 1 when
# it matches nothing, so an empty answer with exit 1 is an empty listing.
lsof_rows() {
  local out rc
  out=$(lsof -nP "$@" -F pcn 2>/dev/null); rc=$?
  [ "$rc" -eq 0 ] || { [ "$rc" -eq 1 ] && [ -z "$out" ]; } || return 1
  awk '/^p/ { p = substr($0, 2) } /^c/ { c = substr($0, 2) } /^n/ { print p "\t" c "\t" substr($0, 2) }' <<<"$out"
}
# <listing> as a JSON array of {name, detail, pid}, or `null` when it failed.
listing() {
  local out
  case $1 in
    containers) out=$(docker ps -a --no-trunc --format '{{.ID}}\t{{.Names}}' 2>/dev/null) || { echo null; return; }
      jq -Rsc '[split("\n")[] | select(. != "") | split("\t") | {name: .[0], detail: (.[1] // "")}]' <<<"$out" ;;
    volumes|networks) out=$(docker "${1%s}" ls --format '{{.Name}}' 2>/dev/null) || { echo null; return; }
      jq -Rsc '[split("\n")[] | select(. != "") | {name: ., detail: ""}]' <<<"$out" ;;
    ports) out=$(lsof_rows -iTCP -sTCP:LISTEN) || { echo null; return; }
      jq -Rsc '[split("\n")[] | select(. != "") | split("\t")
        | {name: (.[2] | sub(".*:"; "")), detail: "pid \(.[0]) (\(.[1]))", pid: .[0]}] | unique_by(.name)' <<<"$out" ;;
    processes) out=$(lsof_rows -d cwd) || { echo null; return; }
      while IFS=$'\t' read -r pid _ dir; do
        [ -n "$pid" ] || continue
        case $dir/ in "$wt"/*) ;; *) continue ;; esac
        ! ours "$pid" || continue
        args=$(ps -o args= -p "$pid" 2>/dev/null) || continue
        jq -cn --arg p "$pid" --arg a "$args" '{name: $p, detail: $a}'
      done <<<"$out" | jq -sc . ;;
    emulators) out=$(adb devices 2>/dev/null) || { echo null; return; }
      jq -Rsc '[split("\n")[] | select(startswith("emulator-")) | split("\t")[0] | {name: ., detail: ""}]' <<<"$out" ;;
    # Piped, not captured: a command substitution drops the NUL separators.
    files) { git -C "$wt" ls-files --others --directory -z 2>/dev/null || echo FAILED; } \
        | jq -Rsc 'if endswith("FAILED\n") then null else [split("\u0000")[] | select(. != "") | {name: ., detail: ""}] end' ;;
  esac
}
listings="containers volumes networks ports processes emulators files"
snapshot() {
  local k s='{}'
  for k in $listings; do s=$(jq -c --arg k "$k" --argjson v "$(listing "$k")" '.[$k] = $v' <<<"$s"); done
  printf '%s' "$s"
}
# The singular kind an entry id opens with.
kind_of() { case $1 in processes) echo process ;; *) echo "${1%s}" ;; esac; }

case $verb in
before)
  [ "$(jq '.before != null' <<<"$ledger")" = false ] || ship_fail "the ledger already has its before snapshot: a second would reset the baseline"
  snap=$(snapshot)
  ledger=$(jq -c --argjson s "$snap" '.before = $s' <<<"$ledger"); save
  jq -c '{unavailable: [to_entries[] | select(.value == null) | .key]}' <<<"$snap" ;;
after)
  [ "$(jq '.before != null' <<<"$ledger")" = true ] || ship_fail "no before snapshot: run \`audit-ledger before\` before the audit's first start"
  snap=$(snapshot); added='[]'
  for k in $listings; do
    kd=$(kind_of "$k")
    new=$(jq -c --arg k "$k" --arg kd "$kd" --argjson now "$snap" '. as $l
      | if $l.before[$k] == null or $now[$k] == null then []
        else [$now[$k][] | .name as $n | select(any($l.before[$k][]; .name == $n) | not)
              | {id: "\($kd):\(.name)", kind: $kd, name, detail, pid: (.pid // null)}
              | .id as $i | select(any($l.entries[]; .id == $i) | not)] end' <<<"$ledger")
    ledger=$(jq -c --argjson n "$new" '.entries += [$n[] | . + {undo: null, source: "after", kept: false, removed: false}]' <<<"$ledger")
    added=$(jq -c --argjson n "$new" '. + [$n[].id]' <<<"$added")
  done
  save
  jq -cn --argjson a "$added" --argjson s "$snap" --argjson b "$(jq -c .before <<<"$ledger")" \
    '{added: $a, unavailable: [($s, $b) | to_entries[] | select(.value == null) | .key] | unique}' ;;
teardown)
  profile=$wt/$SHIP_PROFILE_REL
  [ -f "$profile" ] || ship_fail "no profile at $profile"
  verifs=$(ship_verifications "$profile") || ship_tooling "cannot read $profile"
  jq -e --arg v "$arg" 'any(.[]; .name == $v)' <<<"$verifs" >/dev/null || ship_fail "no Verification named $arg in $SHIP_PROFILE_REL"
  block=$(jq -r --arg v "$arg" 'first(.[] | select(.name == $v)) | .teardown // ""' <<<"$verifs")
  items=$(jq -Rsc --arg v "$arg" '[splits("[,\n]") | gsub("^\\s+|\\s+$"; "") | select(. != "")
    | (if test(" = ") then (split(" = ") | {what: (.[0] | gsub("\\s+$"; "")), undo: (.[1:] | join(" = ") | gsub("^\\s+"; ""))}) else {what: ., undo: null} end)
    | {id: "teardown:\($v):\(.what)", kind: "teardown", name: .what, detail: "", pid: null, undo, source: "teardown \($v)", kept: false, removed: false}]' <<<"$block")
  [ -n "$block" ] || items='[]'
  new=$(jq -c --argjson i "$items" '. as $l | [$i[] | .id as $x | select(any($l.entries[]; .id == $x) | not)]' <<<"$ledger")
  ledger=$(jq -c --argjson n "$new" '.entries += $n' <<<"$ledger"); save
  jq -cn --argjson n "$new" '{added: [$n[].id]}' ;;
keep)
  jq -e --arg i "$arg" 'any(.entries[]; .id == $i)' <<<"$ledger" >/dev/null || ship_fail "no ledger entry $arg"
  ledger=$(jq -c --arg i "$arg" '.entries |= map(if .id == $i then .kept = true else . end)' <<<"$ledger"); save
  jq -cn --arg i "$arg" '{id: $i, kept: true}' ;;
list)
  jq -c '{entries: [.entries[] | del(.pid)]}' <<<"$ledger" ;;
clean)
  # The host loads before anything is removed, so a tooling failure touches nothing.
  [ -z "$closes" ] || ship_load_host
  failed=false; cannot='[]'
  done_() { ledger=$(jq -c --arg i "$1" '.entries |= map(if .id == $i then .removed = true else . end)' <<<"$ledger"); save; }
  undone() { cannot=$(jq -c --arg i "$1" --arg w "$2" '. + [{id: $i, why: $w}]' <<<"$cannot"); [ "${3:-}" = bare ] || failed=true; }
  todo() { jq -r --arg k "$1" '.entries[] | select(.kind == $k and (.kept | not) and (.removed | not)) | [.id, .name, (.undo // ""), .detail] | join("\u001f")' <<<"$ledger"; }
  log=$(mktemp) || ship_tooling "cannot create a temp file"
  while IFS=$'\x1f' read -r i name undo _; do
    [ -n "$i" ] || continue
    if [ -z "$undo" ]; then undone "$i" "no undo command" bare; continue; fi
    case /$undo/ in //*|*/../*) undone "$i" "undo command $undo is not a path inside the worktree"; continue ;; esac
    [ -x "$wt/$undo" ] || { undone "$i" "undo command $undo is not an executable in the worktree (an item names one, with no arguments)"; continue; }
    if ( cd "$wt" && "./$undo" ) >"$log" 2>&1; then done_ "$i"
    else undone "$i" "$undo failed: $(tail -n 5 "$log" | tr '\n' ' ')"; fi
  done < <(todo teardown)
  while IFS=$'\x1f' read -r i name _ detail; do
    [ -n "$i" ] || continue
    # ps, not kill -0: kill -0 also fails (EPERM) on a live process this user cannot signal.
    alive() { ps -p "$name" >/dev/null 2>&1; }
    if ! alive; then done_ "$i"; continue; fi
    [ "$(ps -o args= -p "$name" 2>/dev/null)" = "$detail" ] \
      || { undone "$i" "pid $name now runs another command; left running"; continue; }
    # A process that exited between the check and the kill is gone, not unsignalable.
    if ! kill "$name" 2>"$log"; then
      if alive; then undone "$i" "cannot signal pid $name: $(tail -n 5 "$log" | tr '\n' ' ')"; else done_ "$i"; fi
      continue
    fi
    for _ in 1 2 3 4 5 6 7 8 9 10; do alive || break; sleep 0.5; done
    if alive; then undone "$i" "pid $name did not stop on SIGTERM"; else done_ "$i"; fi
  done < <(todo process)
  rm_one() { # <kind> <id> <command...>
    local k=$1 i=$2; shift 2
    if "$@" >"$log" 2>&1; then done_ "$i"; else undone "$i" "$k removal failed: $(tail -n 5 "$log" | tr '\n' ' ')"; fi
  }
  while IFS=$'\x1f' read -r i name _; do [ -z "$i" ] || rm_one emulator "$i" adb -s "$name" emu kill; done < <(todo emulator)
  while IFS=$'\x1f' read -r i name _; do [ -z "$i" ] || rm_one container "$i" docker rm -f "$name"; done < <(todo container)
  while IFS=$'\x1f' read -r i name _; do [ -z "$i" ] || rm_one network "$i" docker network rm "$name"; done < <(todo network)
  while IFS=$'\x1f' read -r i name _; do [ -z "$i" ] || rm_one volume "$i" docker volume rm "$name"; done < <(todo volume)
  while IFS=$'\x1f' read -r i name _; do
    [ -n "$i" ] || continue
    rm -rf -- "${wt:?}/$name" 2>"$log"
    if [ -e "$wt/$name" ] || [ -L "$wt/$name" ]; then undone "$i" "could not remove $name: $(tail -n 5 "$log" | tr '\n' ' ')"; else done_ "$i"; fi
  done < <(todo file)
  if [ -n "$(todo port)" ]; then
    if now=$(listing ports) && [ "$now" != null ]; then
      while IFS=$'\x1f' read -r i name _; do
        [ -n "$i" ] || continue
        held=$(jq -r --arg n "$name" '.[] | select(.name == $n) | .detail' <<<"$now")
        if [ -n "$held" ]; then undone "$i" "still listening, held by $held"; else done_ "$i"; fi
      done < <(todo port)
    else
      while IFS=$'\x1f' read -r i _; do [ -z "$i" ] || undone "$i" "cannot read the listeners"; done < <(todo port)
    fi
  fi
  save
  issue=null
  if [ -n "$closes" ]; then
    err=null; unread=false
    # Each failed read or write joins `error` with the host's answer.
    note_err() { err=$(jq -cn --argjson p "$err" --arg e "$1" 'if $p == null then $e else "\($p); \($e)" end'); }
    # A failed read writes nothing: the report still prints, naming the read.
    got=$(host_issue_get "$closes" 2>"$log") || { note_err "cannot read issue $closes: $got $(tail -n 5 "$log" | tr '\n' ' ')"; unread=true; got='{"assignees": [], "labels": []}'; }
    roles=(); for r in ready-for-agent ready-for-human needs-triage needs-info; do roles+=("$(ship_triage_label "$r")"); done
    rolesj=$(printf '%s\n' "${roles[@]}" | jq -Rsc 'split("\n") | map(select(. != ""))')
    unassigned='[]'; stripped='[]'
    while IFS= read -r a; do
      [ -n "$a" ] || continue
      if out=$(host_issue_unassign "$closes" "$a" 2>&1); then unassigned=$(jq -c --arg a "$a" '. + [$a]' <<<"$unassigned")
      else note_err "cannot unassign $a: $out"; fi
    done < <(jq -r '.assignees[]' <<<"$got")
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      if out=$(host_issue_remove_label "$closes" "$l" 2>&1); then stripped=$(jq -c --arg l "$l" '. + [$l]' <<<"$stripped")
      else note_err "cannot remove label $l: $out"; fi
    done < <(jq -r --argjson r "$rolesj" '.labels[] | select(IN($r[]))' <<<"$got")
    released=false
    if [ "$unread" = false ]; then
      if ! back=$(host_issue_get "$closes" 2>"$log"); then note_err "cannot read issue $closes back: $back $(tail -n 5 "$log" | tr '\n' ' ')"
      elif jq -e --argjson r "$rolesj" '(.assignees | length) == 0 and ([.labels[] | select(IN($r[]))] | length) == 0' <<<"$back" >/dev/null; then released=true
      fi
    fi
    [ "$err" = null ] || jq -r . <<<"$err" >&2
    [ "$released" = true ] || failed=true
    issue=$(jq -cn --argjson n "$closes" --argjson u "$unassigned" --argjson s "$stripped" --argjson r "$released" --argjson e "$err" \
      '{number: $n, unassigned: $u, labels_removed: $s, released: $r, error: $e}')
  fi
  # removed and kept are read from the ledger, so a rerun after a clean cut
  # short still reports what the first attempt removed.
  jq -c --argjson c "$cannot" --argjson i "$issue" \
    '{removed: [.entries[] | select(.removed) | .id], kept: [.entries[] | select(.kept) | .id], cannot_undo: $c, issue: $i}' <<<"$ledger"
  [ "$failed" = false ] ;;
esac
