# Shared by the super-agent watch tests: fake `t3` and `gh` on PATH, a ledger,
# `W` (watch polling each second, no recheck), and `fixture`, two observed tickets.
# shellcheck disable=SC2034  # s, calls and base are read by the sourcing test
s=skills/super-agent/scripts
tmp=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fake"
export PATH="$tmp/bin:$PATH" SA_FAKE=$tmp/fake XDG_CONFIG_HOME=$tmp/config
sa_fake_install "$tmp/bin"
led=$tmp/ledger.json
# present whatever the real clock reads: off hours would hold the block (posture.json beside the ledger)
printf '{"present_until": 9999999999}\n' > "$tmp/posture.json"
repo=Gharib89/skills
W() { bash "$s/watch.sh" --ledger "$led" --interval 1 --recheck 0 "$@"; }
calls() { cat "$SA_FAKE/calls" 2>/dev/null; }
base='{"status":"running","run_count":1,"pending":0,"pr":{"number":null,"state":"none"}}'

# fixture <stage-of-6>: two tickets, 5 and 6, each observed running its first run
fixture() {
  rm -f "$led" "$SA_FAKE/calls" "$SA_FAKE/proc-calls"
  for n in 5 6; do
    bash "$s/ledger.sh" --ledger "$led" add --repo $repo --number $n --thread "t-$n" \
      --worktree "/wt/$n" --branch "feat/x-$n" >/dev/null
    bash "$s/ledger.sh" --ledger "$led" set "$repo#$n" observed "$base" >/dev/null
    sa_thread "t-$n" running 1 0 "/wt/$n" "feat/x-$n"
    sa_pr $repo "feat/x-$n" none
  done
  [ "${1:-}" = settled ] && sa_stage "$led" "$repo#6" settled
  return 0
}
# the event of an answer's JSON line (a watcher exit after its own reconcile adds a text section)
event() { jq -r '[(.key // "null"), .event] | join(" ")' <<<"${1%%$'\n'*}"; }
