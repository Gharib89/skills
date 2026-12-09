#!/usr/bin/env bash
# Shared setup for the audit-ledger tests: a scratch repo, the record root and
# fakes for `docker`, `lsof` and `adb` on PATH, each answering from a fixture
# file under $fix, and the Host fake (tests/host-fake.sh). Sourced after
# tests/lib.sh from the repo root, never run.
# shellcheck disable=SC2034 # variables the sourcing test reads

mech=$PWD/skills/ship-run/scripts/audit-ledger.sh
work=$(mktemp -d)
sleeper=
trap '[ -z "$sleeper" ] || kill "$sleeper" 2>/dev/null; rm -rf "$work"' EXIT
repo=$work/repo; fix=$work/fix; rec=$work/rec; bin=$work/bin
export SHIP_FAKE=$work/fake SHIP_HOST_ADAPTER=$PWD/tests/host-fake.sh LEDGER_FIX=$fix
mkdir -p "$repo" "$fix" "$rec/ship-audit-pr-9" "$bin" "$SHIP_FAKE"
: > "$rec/ship-audit-pr-9/run.md"
git -C "$repo" init -q
git -C "$repo" remote add origin https://github.com/owner/repo.git
git -C "$repo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
repo=$(cd "$repo" && pwd -P)

# docker: `ps`, `volume ls` and `network ls` print their fixture, and fail
# when it is absent (a daemon that is down); a removal logs and succeeds,
# unless its name is a line of the `gone` fixture (already removed).
cat > "$bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "ps "*) f=docker-ps ;;
  "volume ls") f=docker-volume ;;
  "network ls") f=docker-network ;;
  *) echo "docker $*" >> "$LEDGER_FIX/calls"
    ! grep -qxF -- "${*: -1}" "$LEDGER_FIX/gone" 2>/dev/null || { echo "not found" >&2; exit 1; }
    exit 0 ;;
esac
[ -f "$LEDGER_FIX/$f" ] && cat "$LEDGER_FIX/$f"
EOF
# lsof: the listeners for `-iTCP`, the working directories for `-d cwd`.
cat > "$bin/lsof" <<'EOF'
#!/usr/bin/env bash
case " $* " in
  *" -iTCP "*) f=lsof-listen ;;
  *) f=lsof-cwd ;;
esac
[ -f "$LEDGER_FIX/$f" ] || exit 1
cat "$LEDGER_FIX/$f"
EOF
# adb: `devices` prints its header and the fixture; anything else logs.
cat > "$bin/adb" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = devices ]; then
  [ -f "$LEDGER_FIX/adb-devices" ] || exit 1
  printf 'List of devices attached\n'; cat "$LEDGER_FIX/adb-devices"; exit 0
fi
echo "adb $*" >> "$LEDGER_FIX/calls"
EOF
chmod +x "$bin"/*
export PATH=$bin:$PATH

