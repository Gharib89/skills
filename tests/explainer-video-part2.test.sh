#!/usr/bin/env bash
# Part 2 of explainer-video's Node tests: tests/explainer-video.test.sh says how
# the files are dealt out, and tests/explainer-video-turn.test.sh holds the parts
# to the whole set.
set -uo pipefail
exec bash "$(dirname "${BASH_SOURCE[0]}")/explainer-video.test.sh" --part 2
