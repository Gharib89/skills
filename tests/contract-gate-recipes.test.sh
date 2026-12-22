#!/usr/bin/env bash
# scripts/contract-check.sh check 14, widened (#1181): a recipe in a skill's
# Markdown that omits a required flag or a <json> value form fails the gate,
# whether it is written as a bare name, `<name>.sh` or a path to the script, over
# a line break, as a verb of a mechanic with alternatives or in a shell fence.
# Split from tests/contract-gate-usage.test.sh; the shared fixtures are in
# tests/contract-gate-lib.sh.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
source tests/lib.sh
source tests/contract-gate-lib.sh

# 14, widened (#1181): the gaps four super-agent PRs shipped a recipe through.
# Real super-agent mechanics, since `ledger` has the alternatives and the `<json>`
# slot. One bad doc with a line per gap, and its corrected twin alone.
# Each case keeps only the mechanics its own doc names: checks 2, 4, 5 and 12
# spawn every mechanic in the directory, which is nearly all of a run's cost,
# and the gate's `contract` row already holds the real super-agent tree to the
# whole contract.
sa=$fixture/sa
mechanics() { # <mechanic>...: a tree holding only these, their libraries and the case's doc
  local m
  rm -rf "$sa"; mkdir -p "$sa/scripts"
  cp -r skills/super-agent/scripts/lib skills/super-agent/scripts/*.d "$sa/scripts/" || exit 2
  for m in _lib "$@"; do cp "skills/super-agent/scripts/$m.sh" "$sa/scripts/" || exit 2; done
}
mechanics quota ledger
cat > "$sa/zz.md" <<'EOT'
By name: `quota.sh --save f --wake w` and `scripts/quota.sh --save f --wake w`.
By verb: `ledger.sh --ledger l wait k --after j`.
Over a line: `ledger.sh --ledger l wait k
--after j`.
By value: `ledger.sh --ledger l set k branch main`.
By lead flag: `ledger.sh get k`.

```sh
scripts/quota.sh --save f --wake w
FOO=1 scripts/ledger.sh --ledger l wait k \
  --after j | jq .
```

Samples are not read: a text fence, a fence marked, a span marked, a bare name.

```text
scripts/quota.sh --save f --wake w
```

<!-- contract-check: sample -->
```sh
scripts/quota.sh --save f --wake w
```

`quota.sh --save f --wake w` <!-- contract-check: sample -->

~~~bash
$ quota.sh --save f --wake w; echo ok
scripts/quota.sh --save f --wake w && true
~~~

```console
quota.sh --fleet=f --save f --wake w > out
quota.sh --save f --wake w 2>&1
```

Naming the tool is no call: `quota.sh`, `ledger.sh wait`, `run-file gate clean`, `quota.sh --help`.
EOT
run "$sa/scripts" "$sa"
check_rc "a recipe that omits a required flag or value form fails, fenced or not" 1 "$rc"
check "and each gap is named at its line: name form, verb, line break, value, lead flag, fence"   "$sa/zz.md:1: \`quota.sh --save f --wake w\` lacks --fleet from quota's usage line
$sa/zz.md:1: \`scripts/quota.sh --save f --wake w\` lacks --fleet from quota's usage line
$sa/zz.md:2: \`ledger.sh --ledger l wait k --after j\` lacks --reason from ledger's usage line
$sa/zz.md:3: \`ledger.sh --ledger l wait k --after j\` lacks --reason from ledger's usage line
$sa/zz.md:5: \`ledger.sh --ledger l set k branch main\` gives main where ledger's usage line takes a <json> value; quote a string as '\"text\"'
$sa/zz.md:6: \`ledger.sh get k\` lacks --ledger from ledger's usage line
$sa/zz.md:9: \`scripts/quota.sh --save f --wake w\` lacks --fleet from quota's usage line
$sa/zz.md:10: \`scripts/ledger.sh --ledger l wait k --after j\` lacks --reason from ledger's usage line
$sa/zz.md:28: \`quota.sh --save f --wake w\` lacks --fleet from quota's usage line
$sa/zz.md:29: \`scripts/quota.sh --save f --wake w\` lacks --fleet from quota's usage line
$sa/zz.md:34: \`quota.sh --save f --wake w\` lacks --fleet from quota's usage line" "$out"

# The #1166 gap: a span that names no mechanic, only a verb of the one the
# paragraph named last, is read as that mechanic's call. A fence line holding the
# marker is a sample, so it is skipped and the other lines stay checked.
cat > "$sa/zz.md" <<'EOT'
Run `ledger.sh --ledger l get k`, then `wait k --after j` (no reason).

A new paragraph forgets it: `wait k --after j`.

```sh
quota.sh --save f --wake w  # contract-check: sample
quota.sh --save f --wake w
```
EOT
run "$sa/scripts" "$sa"
check_rc "a verb-only span fails as the last mechanic's call, a marked fence line does not" 1 "$rc"
check "and only the unmarked lines are named" "$sa/zz.md:1: \`ledger wait k --after j\` lacks --reason from ledger's usage line
$sa/zz.md:1: \`ledger wait k --after j\` lacks --ledger from ledger's usage line
$sa/zz.md:7: \`quota.sh --save f --wake w\` lacks --fleet from quota's usage line" "$out"

# launch's ticket form has no verb, so it is picked by its first flag, --fleet, which its
# `task` form also takes: a `launch task` call is held to the task form alone (#1388).
mechanics launch
cat > "$sa/zz.md" <<'EOT'
`launch.sh task s --ask a --fleet f --ledger l --quota q --machine m --job code --no-skill` and `launch.sh o/n#1 --fleet f --ledger l --quota q --machine m`.
EOT
run "$sa/scripts" "$sa"
check "a verb form's call is not held to the verbless form its flag also selects" "$sa/zz.md:1: \`launch.sh o/n#1 --fleet f --ledger l --quota q --machine m\` lacks --thread from launch's usage line" "$out"

mechanics quota ledger setup route
cat > "$sa/zz.md" <<'EOT'
By name: `quota.sh --fleet f --save f --wake w` and `scripts/quota.sh --fleet f --save f --wake w`.
By verb: `ledger.sh --ledger l wait k --reason r --after j`.
Over a line: `ledger.sh --ledger l wait k
--reason r --after j`.
By value: `ledger.sh --ledger l set k branch '"main"'` and `ledger.sh --ledger l set k stalls 0`.
By lead flag: `ledger.sh --ledger l get k`.
A group as the usage line writes it: `setup.sh (--propose | --write)`.

```sh
scripts/quota.sh --fleet f --save f --wake w
FOO=1 scripts/ledger.sh --ledger l wait k --reason r \
  --after j | jq .
```

~~~bash
$ quota.sh --fleet f --save f --wake w; echo ok
scripts/quota.sh --fleet f --save f --wake w && true
~~~

```console
quota.sh --fleet=f --save f --wake w > out
```

```sh
shellcheck scripts/quota.sh scripts/route.sh
git diff -- scripts/quota.sh README.md
```

By value: `ledger.sh --ledger l set k branch "\"main\""` and `ledger.sh --ledger l set k x [1]`.
EOT
run "$sa/scripts" "$sa"
check_rc "the corrected recipes pass" 0 "$rc"
check "and print nothing" "" "$out"

finish
