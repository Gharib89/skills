# Reads go over SSH, writes go over a T3 environment

The super agent reached every machine through its T3 environment id alone, and the glossary said so: "a machine is reached only through its T3 environment id". Reading a machine that way costs a scratch thread per question, so "is the laptop up" or "tail the deploy log on the server" became a thread launch, and a machine the owner wants watched but never worked on could not be read at all. Key-only SSH answered on every machine of the owner's in 1 to 4 seconds (measured in #1321). This decision reverses that glossary sentence: a machine is now reached two ways, and which way depends on whether the call reads or writes.

## Considered Options

- **Everything through T3 environments (rejected):** every read becomes a scratch thread, and a machine with no T3 server cannot be read.
- **SSH for everything (rejected):** launching and steering work over SSH bypasses T3's threads, the ledger and the call guard's send rules.
- **Free-form SSH commands for reads (rejected):** read-only would rest on the model choosing harmless commands.
- **Reads over SSH through fixed checks, writes over T3 (chosen).**

## Consequences

- The fleet file gains one `ssh` string per machine (`user@host` or a config alias). Setup proposes it from the linked environment's own host name, tests it key-only and records it only when the test passes, and does not add a linked machine whose test fails. A **check-only machine** (an `ssh` string, `check_only: true`, no environment id) is read and never placed on.
- A **machine check**, `machine-check.sh <machine> <check>`, is the only read: eight fixed, read-only checks, no free-form command and no sudo (`needs-root` instead). Every call is batch mode, never accepts a new host key, and makes one attempt with a 6 second connect timeout; an unreachable host is an answer, `unreachable` with SSH's reason, and never changes placement, which keeps T3's own reachability.
- The call guard refuses a direct `ssh`, `scp` or `rsync` call, so the script is the only route. It reads the command's text, a speed bump against a slip rather than a sandbox.
- Launching, steering and anything that writes (a worktree removal included) stay on T3 environments.
- An asked machine check runs inline in the super agent's own thread, the one exception to launching an owner's non-routing ask as a task thread.

## Amended by #1400

One write goes over SSH, by name: the posture script (`posture.sh`) runs `t3 connect publish` (or `t3 connect publish --disable`) followed by `t3 connect status` on each linked machine, over its fleet-file `ssh` string, at every posture change. Measured on 24 Nov: with publishing off on the super agent's machine, a linked machine's turn end still reached the owner's phone as `Done`, since each machine publishes on its own switch, and no T3 tool or CLI argument reaches another machine's switch. The command is fixed, only the posture script sends it, and a check-only machine is never touched. A machine that does not answer keeps its last state and the wake timer's tick retries it; no need is raised. The call guard still refuses a direct `ssh` call by the model. The scorecard also reads each linked machine's T3 service log over SSH with one fixed command, a read.

## Amended by #1383

Scripts now make two more fixed SSH reads beside the machine check, with the same batch-mode options and never a command the model writes. The watcher, reconcile and `launch record` read a linked machine's threads with `t3 thread show` on that machine (`lib/remote.sh`), one call per machine; setup and placement read its load with `probe.sh` (`sa_ssh_probe` in `lib/ssh.sh`). `t3 thread show` has no environment flag, so no T3 environment route can answer the thread read. The machine check stays the only read the super agent asks for, and the call guard still refuses a direct `ssh` call.
