#!/usr/bin/env bash
# The preview of the site with its drafts, and the review of the drafts on top
# of it (see "Draft review" in CLAUDE.md). The two run until one of them stops
# or this script is interrupted, and neither is left behind.
#
# usage: build-scripts/watch-drafts.sh [arguments of `site watch`]
set -euo pipefail

cd "$(dirname "$0")/.."

DRAFTS=1 stack exec -- site watch "$@" &
preview=$!
build-scripts/draft-review/serve.py &
review=$!

trap 'kill "$preview" "$review" 2>/dev/null || true' EXIT
trap 'exit 130' INT TERM

while kill -0 "$preview" 2>/dev/null && kill -0 "$review" 2>/dev/null; do
    sleep 1
done
echo "error: the preview or the review stopped: stopping the other" >&2
exit 1
