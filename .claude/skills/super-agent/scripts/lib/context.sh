# What the compact guard and the scorecard both read a transcript by: the context
# point, and which entries are real calls. One definition each, so the guard and
# the scorecard's share of calls over the point cannot disagree on either.

# The context, in tokens, past which the pinned thread is told to compact.
# shellcheck disable=SC2034  # read by compact-guard.sh and scorecard.sh
sa_context_limit=150000

# jq def `real_call`: a raw transcript entry that is a real call, not a sidechain
# entry nor a synthetic one. Prepend it to a jq program that reads raw entries.
# shellcheck disable=SC2034  # read by compact-guard.sh and scorecard.d/slim.sh
sa_jq_real_call='def real_call: type == "object" and .type == "assistant" and (.isSidechain | not) and .message.model != "<synthetic>";'
